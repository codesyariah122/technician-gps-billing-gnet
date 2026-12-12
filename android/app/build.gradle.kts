import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val signingDir = System.getenv("GNET_TECHNICIAN_GPS_SIGNING_DIR")
    ?: System.getenv("LOCALAPPDATA") + "/GNET/TechnicianGpsSigning/ReleaseKeyV1"
val signingPropertiesFile = file(signingDir + "/key.properties")
val signingProperties = Properties().apply {
    if (signingPropertiesFile.isFile) signingPropertiesFile.inputStream().use { load(it) }
}

android {
    namespace = "id.gnet.mobile"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    defaultConfig {
        applicationId = "id.gnet.mobile"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }
    signingConfigs {
        if (signingPropertiesFile.isFile) {
            create("gnetRelease") {
                storeFile = file(signingProperties.getProperty("storeFile"))
                storePassword = signingProperties.getProperty("storePassword")
                keyAlias = signingProperties.getProperty("keyAlias")
                keyPassword = signingProperties.getProperty("keyPassword")
            }
        }
    }
    buildTypes {
        release {
            if (!signingPropertiesFile.isFile) {
                throw GradleException("GNET release signing is not configured. Missing external key.properties: " + signingPropertiesFile)
            }
            signingConfig = signingConfigs.getByName("gnetRelease")
        }
    }
}
kotlin {
    compilerOptions { jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17 }
}
flutter { source = "../.." }