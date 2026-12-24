package com.catkeyboard

import android.app.Activity
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView

/** Walks through enabling the keyboard, with a field to try it in. */
class SetupActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val pad = (20 * resources.displayMetrics.density).toInt()
        val preview = ImageView(this)
        val field = EditText(this).apply {
            hint = getString(R.string.setup_try)
            if (Build.VERSION.SDK_INT >= 31) {
                setOnReceiveContentListener(arrayOf("image/*")) { _, payload ->
                    val uri = payload.clip.getItemAt(0).uri
                    if (uri == null) {
                        payload // plain text: let the field handle it
                    } else {
                        preview.setImageURI(uri)
                        null
                    }
                }
            }
        }
        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(pad, pad, pad, pad)
            addView(TextView(context).apply {
                setText(R.string.setup_intro)
                textSize = 16f
            })
            addView(Button(context).apply {
                setText(R.string.setup_enable)
                setOnClickListener { startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS)) }
            })
            addView(Button(context).apply {
                setText(R.string.setup_pick)
                setOnClickListener {
                    getSystemService(InputMethodManager::class.java).showInputMethodPicker()
                }
            })
            addView(field)
            addView(preview)
        })
    }
}
