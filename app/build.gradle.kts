plugins {
    id("com.android.application")
}

android {
    namespace = "com.catkeyboard"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.catkeyboard"
        minSdk = 28 // switchToPreviousInputMethod()
        targetSdk = 34 // 35+ forces edge-to-edge, which would need inset handling
        versionCode = 6
        versionName = "1.5"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

// The unit tests read these two files, so a change to either has to run them again.
tasks.withType<Test>().configureEach {
    inputs.file("src/main/assets/kitchen.bin")
    inputs.file("../tools/search_checks.txt")
}

dependencies {
    implementation("androidx.core:core:1.13.1") // FileProvider
    testImplementation("junit:junit:4.13.2")
}
