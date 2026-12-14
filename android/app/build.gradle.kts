import java.security.KeyStore
import java.security.PrivateKey
import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val explicitSigningDir = System.getenv("GNET_TECHNICIAN_GPS_SIGNING_DIR")
    ?.trim()
    ?.takeIf { it.isNotEmpty() }
val windowsLocalAppData = System.getenv("LOCALAPPDATA")
    ?.trim()
    ?.takeIf { it.isNotEmpty() }
val signingDir = when {
    explicitSigningDir != null -> file(explicitSigningDir)
    windowsLocalAppData != null -> file(windowsLocalAppData).resolve("GNET/TechnicianGpsSigning/ReleaseKeyV1")
    else -> file(System.getProperty("user.home")).resolve(
        "Library/Application Support/GNET/TechnicianGpsSigning/ReleaseKeyV1",
    )
}
val signingPropertiesFile = signingDir.resolve("key.properties")
val signingProperties = Properties()
val signingPropertiesReadable = try {
    if (signingPropertiesFile.isFile) {
        signingPropertiesFile.inputStream().use(signingProperties::load)
        true
    } else {
        false
    }
} catch (_: Exception) {
    false
}
val requiredSigningProperties = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
val signingPropertiesComplete = signingPropertiesReadable && requiredSigningProperties.all {
    !signingProperties.getProperty(it).isNullOrBlank()
}
val configuredStoreFile = signingProperties.getProperty("storeFile")?.trim()?.takeIf { it.isNotEmpty() }
val configuredKeyStoreFile = configuredStoreFile?.let(::file)
val configuredStoreExtension = configuredStoreFile?.substringAfterLast('.', "")?.lowercase()
val configuredStoreType = signingProperties.getProperty("storeType")
    ?.trim()
    ?.takeIf { it.isNotEmpty() }
    ?: if (configuredStoreExtension in setOf("p12", "pfx")) {
        "PKCS12"
    } else {
        "JKS"
    }
val releaseSigningAvailableAtConfiguration =
    signingPropertiesComplete && configuredKeyStoreFile?.isFile == true

val validateGnetReleaseSigning = tasks.register("validateGnetReleaseSigning") {
    group = "verification"
    description = "Validates the externally supplied GNET Android release signing material."

    doLast {
        fun rejectSigningMaterial(): Nothing = throw GradleException(
            "GNET release signing validation failed. Check the external key.properties, keystore, alias, and passwords.",
        )

        if (!signingPropertiesFile.isFile) rejectSigningMaterial()

        val releaseProperties = Properties()
        try {
            signingPropertiesFile.inputStream().use(releaseProperties::load)
        } catch (_: Exception) {
            rejectSigningMaterial()
        }

        if (requiredSigningProperties.any { releaseProperties.getProperty(it).isNullOrBlank() }) {
            rejectSigningMaterial()
        }

        val storeFileValue = releaseProperties.getProperty("storeFile").trim()
        val keyStoreFile = file(storeFileValue)
        if (!keyStoreFile.isFile) rejectSigningMaterial()

        val keyStoreType = releaseProperties.getProperty("storeType")
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?: if (storeFileValue.substringAfterLast('.', "").lowercase() in setOf("p12", "pfx")) {
                "PKCS12"
            } else {
                "JKS"
            }
        val storePasswordChars = releaseProperties.getProperty("storePassword").toCharArray()
        val keyPasswordChars = releaseProperties.getProperty("keyPassword").toCharArray()
        val validKey = try {
            val keyStore = KeyStore.getInstance(keyStoreType)
            keyStoreFile.inputStream().use { keyStore.load(it, storePasswordChars) }
            keyStore.getKey(releaseProperties.getProperty("keyAlias"), keyPasswordChars) is PrivateKey &&
                !keyStore.getCertificateChain(releaseProperties.getProperty("keyAlias")).isNullOrEmpty()
        } catch (_: Exception) {
            false
        } finally {
            storePasswordChars.fill('\u0000')
            keyPasswordChars.fill('\u0000')
        }

        if (!validKey) rejectSigningMaterial()
    }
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
        if (releaseSigningAvailableAtConfiguration) {
            create("gnetRelease") {
                storeFile = configuredKeyStoreFile
                storePassword = signingProperties.getProperty("storePassword")
                keyAlias = signingProperties.getProperty("keyAlias")
                keyPassword = signingProperties.getProperty("keyPassword")
                storeType = configuredStoreType
            }
        }
    }
    buildTypes {
        release {
            if (releaseSigningAvailableAtConfiguration) {
                signingConfig = signingConfigs.getByName("gnetRelease")
            }
        }
    }
}

androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        // AGP wires this dependency into every task in the release variant,
        // including APK/AAB packaging reached through aggregate tasks.
        variant.lifecycleTasks.registerPreBuild(validateGnetReleaseSigning)
    }
}
kotlin {
    compilerOptions { jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17 }
}
flutter { source = "../.." }
