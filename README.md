# catKeyboard

A keyboard for Android and iOS that searches Google's Emoji Kitchen images. It works alongside your normal
keyboard: switch to it, search, tap an image, and it inserts it and switches back.

## Install on Android

Download [catKeyboard.apk](https://github.com/yum1234/catKeyboard/releases/latest/download/catKeyboard.apk)
on your phone and open it. Android asks you to allow installs from your browser or file
manager the first time. Then open the catKeyboard app and follow its three steps to turn
the keyboard on. Needs Android 9 or newer.

## Searching

- `cat`: everything made with a cat
- `cat + fire`: one of each
- `cat with a smile`: a description. Images that fit every word come first, closest fit
  first, then images that fit only some of the words.

Every cat image has its own written description. Other images are matched on words for the
two emojis they are made from. Search runs on the phone; only the images are downloaded,
from Google's server.

## Building

Needs JDK 17+ and the Android SDK (path in `local.properties`).

    ./gradlew testDebugUnitTest assembleDebug

The APK is written to `app/build/outputs/apk/debug/app-debug.apk`.

## iOS

The code is in `ios/`. iOS keyboards can't insert images, so tapping one copies it and you
paste it into the chat. That, and downloading, needs Allow Full Access turned on.

On a Mac with Xcode:

    brew install xcodegen
    cd ios && swift test && xcodegen generate && open catKeyboard.xcodeproj

Pick your team under Signing for both targets, then run it on your iPhone. Without a Mac,
the workflow in `.github/workflows/ios.yml` builds an unsigned `.ipa` on GitHub, which a
sideloading tool such as AltStore or Sideloadly can sign and install with your Apple ID.

The search code exists twice, in `EmojiIndex.kt` and `EmojiIndex.swift`, with the same tests.

## Improving search

- `tools/looks.txt`: words for an emoji, shared by every image made from it
- `tools/captions.txt`: a description of one specific image

Then download [metadata.json](https://raw.githubusercontent.com/xsalazar/emoji-kitchen-backend/main/app/metadata.json)
(about 100 MB) and run `python tools/build_index.py metadata.json`.

The images are Google's artwork; this project has no license to redistribute them.
