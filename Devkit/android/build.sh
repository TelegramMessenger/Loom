set -euo pipefail
unset CDPATH
cd "$(dirname "$0")"
export ANDROID_HOME=${ANDROID_HOME:-$HOME/Library/Android/sdk}
export ANDROID_NDK_HOME=${ANDROID_NDK_HOME:-$ANDROID_HOME/ndk/30.0.16248370}
export JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home
export RUSTUP_TOOLCHAIN=1.100.0
export PATH="$HOME/Library/Developer/Toolchains/swift-6.4.4-RELEASE.xctoolchain/usr/bin:$HOME/.cargo/bin:$JAVA_HOME/bin:$ANDROID_HOME/build-tools/35.0.0:$PATH"
export LOOM_PORTABLE=1
export LOOM_ANDROID="$PWD/target/aarch64-linux-android/release/libloom_android.a"
screen="${LOOM_ANDROID_SCREEN:-demo}"
ndk="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64"
sdk="$HOME/Library/org.swift.swiftpm/swift-sdks/swift-6.4.4-RELEASE_android.artifactbundle/swift-android/swift-resources/usr/lib/swift-aarch64/android"
if [[ "$screen" != "demo" ]]; then
    test -f ../desktop/assets/prelude/prelude.loom || { echo "Unpack telegram-assets.tar.gz in Devkit/desktop first"; exit 1; }
fi
cargo ndk -t arm64-v8a --platform 28 build --release --locked -j 4
product=build/release/out/Products/Release-android-aarch64/libLoomAndroid.so
if [[ "$LOOM_ANDROID" -nt "$product" ]]; then rm -f "$product"; fi
swift build --package-path ../desktop --scratch-path "$PWD/build/release" --swift-sdk swift-6.4.4-RELEASE_android --triple aarch64-unknown-linux-android28 -c release -j 4 --product LoomAndroid
lib=build/lib/arm64-v8a
rm -rf build/assets build/classes build/dex
mkdir -p "$lib" build/assets build/classes build/dex
"$ndk/bin/llvm-strip" --strip-unneeded -o "$lib/libLoomAndroid.so" "$product"
cp "$ndk/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" "$lib/"
for name in BlocksRuntime dispatch Foundation FoundationEssentials FoundationInternationalization _FoundationICU swift{Android,Core,Dispatch,Observation,Synchronization,_Builtin_float,_Concurrency,_RegexParser,_StringProcessing,_math}; do
    cp "$sdk/lib$name.so" "$lib/"
done
javac --release 11 -classpath "$ANDROID_HOME/platforms/android-35/android.jar" -d build/classes java/org/telegram/loom/android/LoomActivity.java
d8 --min-api 28 --lib "$ANDROID_HOME/platforms/android-35/android.jar" --output build/dex build/classes/org/telegram/loom/android/*.class
cp build/dex/classes.dex build/classes.dex
if [[ "$screen" == "telegram" ]]; then
    COPYFILE_DISABLE=1 tar -cf build/assets/settings.tar -C ../desktop demo/home.loom demo/welcome.loom demo/input.loom fixtures assets
elif [[ "$screen" == "settings" ]]; then
    COPYFILE_DISABLE=1 tar -cf build/assets/settings.tar -C ../desktop fixtures/settings.root.loom fixtures/settings.root.mock.json fixtures/settings.peer-title.shared.loom fixtures/settings.search.text.loom assets/icons assets/prelude assets/theme assets/Localizable.strings
else
    COPYFILE_DISABLE=1 tar -cf build/assets/demo.tar -C ../desktop demo/android-ime.loom
fi
aapt2 compile --dir res -o build/resources.zip
aapt2 link build/resources.zip -I "$ANDROID_HOME/platforms/android-35/android.jar" --manifest AndroidManifest.xml -A build/assets -o build/base.apk
(cd build && zip -q -0 base.apk classes.dex && zip -q -1 base.apk lib/arm64-v8a/*.so)
zipalign -f -p 4 build/base.apk build/aligned.apk
if [[ ! -f build/debug.jks ]]; then
    keytool -genkeypair -keystore build/debug.jks -storepass android -keypass android -alias androiddebugkey -keyalg RSA -validity 3650 -dname 'CN=Android Debug'
fi
apksigner sign --ks build/debug.jks --ks-pass pass:android --out build/LoomAndroid.apk build/aligned.apk
apksigner verify build/LoomAndroid.apk
rm -rf build/test-classes build/test-dex build/test-base.apk build/test-aligned.apk
mkdir -p build/test-classes build/test-dex
javac --release 11 -classpath "$ANDROID_HOME/platforms/android-35/android.jar:build/classes" -d build/test-classes test/java/org/telegram/loom/android/test/ImeInstrumentation.java
d8 --min-api 28 --lib "$ANDROID_HOME/platforms/android-35/android.jar" --classpath build/classes --output build/test-dex build/test-classes/org/telegram/loom/android/test/*.class
aapt2 link -I "$ANDROID_HOME/platforms/android-35/android.jar" --manifest test/AndroidManifest.xml -o build/test-base.apk
cp build/test-dex/classes.dex build/test-classes.dex
(cd build && mv test-classes.dex classes.dex && zip -q -0 test-base.apk classes.dex)
zipalign -f -p 4 build/test-base.apk build/test-aligned.apk
apksigner sign --ks build/debug.jks --ks-pass pass:android --out build/LoomAndroidTest.apk build/test-aligned.apk
apksigner verify build/LoomAndroidTest.apk
