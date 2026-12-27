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
        versionCode = 2
        versionName = "1.1"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    implementation("androidx.core:core:1.13.1") // FileProvider
    testImplementation("junit:junit:4.13.2")
}
