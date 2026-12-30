package com.catkeyboard

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.res.Configuration
import android.graphics.Color
import android.inputmethodservice.InputMethodService
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.text.TextUtils
import android.util.Log
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputContentInfo
import android.view.inputmethod.InputMethodManager
import android.widget.AbsListView
import android.widget.BaseAdapter
import android.widget.FrameLayout
import android.widget.GridView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.core.content.FileProvider
import java.io.File
import java.io.IOException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/** Searches Emoji Kitchen, inserts the chosen image, then returns to the previous keyboard. */
class CatKeyboardService : InputMethodService() {
    private val main = Handler(Looper.getMainLooper())
    private val downloader = Executors.newFixedThreadPool(6)
    private val sender = Executors.newSingleThreadExecutor()
    private lateinit var images: ImageStore
    private val prefs by lazy { getSharedPreferences("recents", MODE_PRIVATE) }
    private val picks by lazy { Picks(prefs.getString("picks", "").orEmpty().split('\n')) } // main thread
    private val tries = Tries() // main thread

    private var query = ""
    private var typed = "" // the last search typed by hand, not one borrowed from an image
    @Volatile private var searchId = 0
    @Volatile private var destroyed = false
    private var inputId = 0
    private var sending = false // an image is being fetched for the chat
    private var leaving = false // the previous keyboard has been asked for
    private var turning = false // the views are being built again for a turned phone
    private var warned = false // the user has been told that images are not loading
    private var status: Int? = null
    private var results: List<Combo> = emptyList()

    private var queryView: TextView? = null
    private var statusView: TextView? = null
    private var keysView: View? = null
    private var grid: GridView? = null

    override fun onCreate() {
        super.onCreate()
        images = ImageStore(this)
        sender.execute { images.trim() }
    }

    override fun onDestroy() {
        destroyed = true
        inputId++ // nothing still on its way may be delivered
        searchId++
        main.removeCallbacksAndMessages(null)
        downloader.shutdownNow()
        sender.shutdownNow()
        super.onDestroy()
    }

    /** Turning the phone builds the views again; the search that was typed stays. */
    override fun onConfigurationChanged(newConfig: Configuration) {
        turning = true
        try {
            super.onConfigurationChanged(newConfig)
        } finally {
            turning = false
        }
    }

    override fun onEvaluateFullscreenMode() = false

    override fun onStartInput(attribute: EditorInfo?, restarting: Boolean) {
        super.onStartInput(attribute, restarting)
        if (!restarting) inputId++
    }

    override fun onStartInputView(info: EditorInfo?, restarting: Boolean) {
        super.onStartInputView(info, restarting)
        if (!restarting && !turning) {
            sending = false
            leaving = false
            warned = false
            keysView?.visibility = View.VISIBLE
            tries.clear()
            setQuery("")
        }
    }

    // ---- Search ----

    private fun setQuery(text: String, byHand: Boolean = true, like: Combo? = null) {
        if (destroyed) return
        query = text
        queryView?.text = text
        if (byHand) {
            typed = text
            tries.typed(text, SystemClock.elapsedRealtime())
        }
        // What was chosen for these words before goes first; what they may have meant
        // before, when they were given up for others, goes on the first screen.
        val chosen = if (byHand) picks.first(text) else emptyList()
        val guessed = if (byHand) picks.guessed(text) else emptyList()
        val id = ++searchId
        if (results.isEmpty()) showStatus(R.string.loading)
        searcher.execute {
            if (id != searchId) return@execute // a newer keystroke is already queued
            val index = try {
                index ?: EmojiIndex.load(applicationContext.assets.open("kitchen.bin")).also { index = it }
            } catch (e: Exception) { // an install that lost its index, or has half of one
                Log.e(TAG, "Could not read the search index", e)
                main.post { if (id == searchId) showStatus(R.string.index_failed) }
                return@execute
            }
            val found = if (text.isBlank()) {
                (index.find(recents()) + index.search("cat")).distinctBy { it.id }
            } else {
                // After a long press, the images most like the one pressed go first.
                val alike = like?.let { index.similar(it) } ?: emptyList()
                val own = (index.find(chosen) + alike + index.search(text)).distinctBy { it.id }
                Picks.withGuesses(own, index.find(guessed))
            }
            main.post {
                if (id == searchId) {
                    results = found
                    if (byHand) tries.shown(text, found.take(10).map { it.id })
                    adapter.notifyDataSetChanged()
                    grid?.setSelection(0)
                    showStatus(if (found.isEmpty()) R.string.no_results else null)
                }
            }
        }
    }

    /**
     * Shows the images most like one, and puts the words that describe it in the search box:
     * they say how it is found, and they find more when the ones like it run out.
     */
    private fun showSimilar(combo: Combo) = searcher.execute {
        val words = index?.describe(combo) ?: return@execute
        main.post {
            keysView?.visibility = View.VISIBLE
            setQuery(words, byHand = false, like = combo)
        }
    }

    private fun showStatus(message: Int?) {
        status = message
        statusView?.text = message?.let { getString(it) }.orEmpty()
    }

    private fun recents() =
        prefs.getString("ids", "").orEmpty().split(',').filter { it.isNotEmpty() }

    private fun remember(combo: Combo, typed: String) {
        // A field that asks keyboards not to learn from it, as a private browser tab does.
        val options = currentInputEditorInfo?.imeOptions ?: 0
        if (options and EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING != 0) return
        val ids = (listOf(combo.id) + recents()).distinct().take(24)
        picks.add(combo.id, typed)
        // What was tried and given up on the way to this image may find it the next time.
        for (earlier in tries.before(combo.id).reversed()) picks.tried(combo.id, earlier)
        tries.clear()
        prefs.edit()
            .putString("ids", ids.joinToString(","))
            .putString("picks", picks.lines.joinToString("\n"))
            .apply()
    }

    // ---- Sending ----

    private fun send(combo: Combo) {
        if (sending || leaving || destroyed) return // a second tap: one image is already on its way
        sending = true
        val id = inputId
        val words = typed // as it is now: a slow download leaves time to type more
        val accepted = currentInputEditorInfo?.contentMimeTypes.orEmpty()
        val type = when {
            STICKER in accepted -> STICKER
            accepted.any { ClipDescription.compareMimeTypes(PNG, it) } -> PNG
            else -> null
        }
        sender.execute {
            val file = try {
                if (type == STICKER) images.sticker(combo) else images.png(combo)
            } catch (e: IOException) {
                Log.w(TAG, "Could not fetch ${combo.url}", e)
                main.post {
                    sending = false
                    if (id == inputId) toast(R.string.download_failed)
                }
                return@execute
            }
            main.post {
                sending = false
                // Don't drop the image into a different chat if the user has moved on.
                if (id == inputId) deliver(combo, file, type, words)
            }
        }
    }

    private fun deliver(combo: Combo, file: File, type: String?, typed: String) {
        val uri = FileProvider.getUriForFile(this, "$packageName.images", file)
        remember(combo, typed)
        if (type == null || !commit(uri, combo.label, type)) {
            val clip = ClipData.newUri(contentResolver, combo.label, uri)
            getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
            toast(R.string.copied)
        }
        goBack()
    }

    private fun commit(uri: Uri, label: String, type: String): Boolean {
        val content = InputContentInfo(uri, ClipDescription(label, arrayOf(type)))
        val flags = InputConnection.INPUT_CONTENT_GRANT_READ_URI_PERMISSION
        return currentInputConnection?.commitContent(content, flags, null) == true
    }

    private fun goBack() {
        if (leaving) return // asking twice would come straight back here
        leaving = true
        inputId++ // an image still on its way is no longer wanted
        main.postDelayed({ leaving = false }, 1500) // in case the other keyboard never comes
        if (!switchToPreviousInputMethod()) {
            getSystemService(InputMethodManager::class.java).showInputMethodPicker()
        }
    }

    private fun toast(message: Int) = Toast.makeText(this, message, Toast.LENGTH_LONG).show()

    // ---- Views ----

    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()

    override fun onCreateInputView(): View {
        val wide = resources.configuration.screenWidthDp > resources.configuration.screenHeightDp
        val keys = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        val keyHeight = if (wide) 34 else 46
        for (letters in listOf("qwertyuiop", "asdfghjkl", "zxcvbnm")) {
            val row = keyRow(keys, keyHeight)
            if (letters.length == 9) row.setPadding(dp(16), 0, dp(16), 0)
            for (c in letters) addKey(row, c.toString()) { setQuery(query + c) }
            if (letters.length == 7) {
                addKey(row, "⌫", 1.6f, R.string.backspace) { setQuery(query.dropLast(1)) }
                    .setOnLongClickListener { setQuery(""); true }
            }
        }
        val bottom = keyRow(keys, keyHeight)
        addKey(bottom, "+", 1.5f) { setQuery(query.trimEnd() + " + ") }
        addKey(bottom, "", 6f, R.string.space) {
            if (query.isNotEmpty() && !query.endsWith(" ")) setQuery("$query ")
        }

        val top = LinearLayout(this)
        addKey(top, "ABC", 1.2f, R.string.back) { goBack() }
        queryView = addKey(top, query, 5f) { keys.visibility = View.VISIBLE }.apply {
            hint = getString(R.string.search_hint)
            setHintTextColor(getColor(R.color.hint))
            gravity = Gravity.CENTER_VERTICAL or Gravity.START
            textSize = 16f
            // A long description stays on one line and keeps its end, where the typing is, in view.
            setSingleLine()
            ellipsize = TextUtils.TruncateAt.START
            setPadding(dp(12), 0, dp(12), 0)
        }
        addKey(top, "✕", 0.8f, R.string.clear) { setQuery("") }

        val gridView = GridView(this).apply {
            numColumns = GridView.AUTO_FIT
            columnWidth = dp(68)
            stretchMode = GridView.STRETCH_COLUMN_WIDTH
            adapter = this@CatKeyboardService.adapter
            setOnItemClickListener { _, _, position, _ -> results.getOrNull(position)?.let(::send) }
            setOnItemLongClickListener { _, _, position, _ ->
                results.getOrNull(position)?.let(::showSimilar)
                true
            }
            setOnScrollListener(object : AbsListView.OnScrollListener {
                // Browsing: give the letters' space to the results. Tap the search box to undo.
                override fun onScrollStateChanged(view: AbsListView, state: Int) {
                    if (state == AbsListView.OnScrollListener.SCROLL_STATE_TOUCH_SCROLL) keys.visibility = View.GONE
                }

                override fun onScroll(v: AbsListView, first: Int, visible: Int, total: Int) = Unit
            })
        }
        val status = TextView(this).apply {
            gravity = Gravity.CENTER
            setTextColor(getColor(R.color.hint))
        }
        grid = gridView
        statusView = status
        keysView = keys
        showStatus(this.status) // what it said before the phone was turned

        val content = FrameLayout(this).apply {
            addView(gridView)
            addView(status)
        }
        val panel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(getColor(R.color.panel))
            setPadding(dp(3), dp(4), dp(3), dp(4))
            addView(top, LinearLayout.LayoutParams(MATCH, dp(46)))
            addView(content, LinearLayout.LayoutParams(MATCH, 0, 1f))
            addView(keys, LinearLayout.LayoutParams(MATCH, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
        // The wrapper keeps our fixed height; the input view's own params get replaced.
        return FrameLayout(this).apply {
            addView(panel, FrameLayout.LayoutParams(MATCH, dp(if (wide) 260 else 390)))
        }
    }

    private fun keyRow(parent: LinearLayout, height: Int) = LinearLayout(this).also {
        parent.addView(it, LinearLayout.LayoutParams(MATCH, dp(height)))
    }

    private fun addKey(
        row: LinearLayout,
        label: String,
        weight: Float = 1f,
        description: Int? = null,
        onClick: () -> Unit,
    ): TextView = TextView(this).apply {
        text = label
        textSize = if (label.length > 1) 14f else 20f
        gravity = Gravity.CENTER
        maxLines = 1
        setTextColor(getColor(R.color.text))
        setBackgroundResource(R.drawable.key)
        description?.let { contentDescription = getString(it) }
        setOnClickListener { onClick() }
        row.addView(this, LinearLayout.LayoutParams(0, MATCH, weight).apply {
            setMargins(dp(2), dp(3), dp(2), dp(3))
        })
    }

    private val adapter = object : BaseAdapter() {
        override fun getCount() = results.size
        override fun getItem(position: Int) = results[position]
        override fun getItemId(position: Int) = position.toLong()

        override fun getView(position: Int, recycled: View?, parent: ViewGroup): View {
            val combo = results[position]
            val view = recycled as? ImageView ?: ImageView(this@CatKeyboardService).apply {
                layoutParams = AbsListView.LayoutParams(MATCH, dp(68))
                setPadding(dp(5), dp(5), dp(5), dp(5))
                setBackgroundColor(Color.TRANSPARENT)
            }
            view.contentDescription = combo.label.replace('_', ' ')
            if (view.tag == combo && view.drawable != null) return view
            view.tag = combo
            view.setImageBitmap(images.cachedThumb(combo))
            if (view.drawable == null || images.cachedThumb(combo) == null) load(combo, view)
            return view
        }

        private fun load(combo: Combo, view: ImageView) = downloader.execute {
            if (view.tag != combo) return@execute // scrolled away before its turn came
            try {
                val bitmap = images.thumb(combo)
                main.post { if (view.tag == combo) view.setImageBitmap(bitmap) }
            } catch (e: IOException) {
                Log.w(TAG, "Could not load ${combo.url}", e)
                main.post {
                    if (view.tag == combo) view.tag = null // retry on next bind
                    if (!warned && !destroyed) { // once, or a grid of blanks explains nothing
                        warned = true
                        toast(R.string.download_failed)
                    }
                }
            }
        }
    }

    private companion object {
        const val TAG = "catKeyboard"
        const val PNG = "image/png"
        const val STICKER = "image/webp.wasticker" // WhatsApp's sticker type
        const val MATCH = ViewGroup.LayoutParams.MATCH_PARENT

        // Kept for as long as Android keeps the app in memory. Every visit to the keyboard is a
        // new service, and reading the index again each time would show "Loading…" each time.
        val searcher: ExecutorService = Executors.newSingleThreadExecutor()
        var index: EmojiIndex? = null // only touched on the searcher thread
    }
}
