# catKeyboard

An Android keyboard for searching Google's Emoji Kitchen images. It works alongside your normal
keyboard: switch to it, search, tap an image, and it inserts it and switches back.

## Searching

- `cat`: everything made with a cat
- `cat + fire`: one of each
- `sad kitty wearing a crown`: a loose description

Search runs on the phone. Only the images are downloaded, from Google's server.

## Building

Needs JDK 17+ and the Android SDK (path in `local.properties`).

    ./gradlew testDebugUnitTest assembleDebug

The APK is written to `app/build/outputs/apk/debug/app-debug.apk`.

## Improving search

- `tools/looks.txt`: words for an emoji, shared by every image made from it
- `tools/captions.txt`: words for one specific image

Then download [metadata.json](https://raw.githubusercontent.com/xsalazar/emoji-kitchen-backend/main/app/metadata.json)
(about 100 MB) and run `python tools/build_index.py metadata.json`.

The images are Google's artwork; this project has no license to redistribute them.
