# GNET Technician GPS Android signing

This app is distributed as APK files outside Google Play. Keep the same Android application ID (id.gnet.mobile) and the same release signing key for every update.

## Local signing files

The release keystore and key.properties are stored outside this repository:

%LOCALAPPDATA%\GNET\TechnicianGpsSigning\ReleaseKeyV1\

The folder ACL is restricted to the current Windows user and SYSTEM. Do not commit either file. The repository ignore rules cover *.jks and key.properties.

Make an encrypted backup of the keystore and protect the signing password in an approved company password manager. Losing or replacing this key prevents existing installs from accepting future APK updates.

To use a different secure folder, set GNET_TECHNICIAN_GPS_SIGNING_DIR to the folder containing key.properties before building.

## Build APKs

    flutter build apk --debug
    flutter build apk --release

Release output is the universal build\app\outputs\flutter-apk\app-release.apk. The tested distribution filename is gnet-technician-gps-v1.0.0.apk.

For each future release, update version in pubspec.yaml with both a higher version name and a higher integer code, for example 1.0.1+2, then rebuild and distribute the APK signed with this same key. Do not use the debug key for distribution.

## Install and update

Connect an Android phone with USB debugging enabled, then run:

    adb devices
    adb install -r build\app\outputs\flutter-apk\gnet-technician-gps-v1.0.0.apk

For direct file installation, transfer the APK to the phone, allow installation for the file manager/browser used to open it, and tap the APK. Updates preserve app data only when the installed app has the same application ID, a higher version code, and the same signing certificate. A debug-signed install cannot be upgraded to this release-signed build; migrating from one requires uninstalling the debug build first and that removes its local data.

## Verification

    $bt = "$env:ANDROID_HOME\build-tools\36.0.0"
    & "$bt\apksigner.bat" verify --verbose --print-certs build\app\outputs\flutter-apk\app-release.apk
    Get-FileHash -Algorithm SHA256 build\app\outputs\flutter-apk\app-release.apk

The release must be installed and exercised on a physical Android phone before company-wide distribution. Confirm login with a test account, GPS permission flows, tracking foreground notification, background updates, Stop/Logout behavior, and update installation using a prior release-signed build.