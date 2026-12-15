#!/usr/bin/env bash
# Run from the bridge: bash scripts/test_event_batch.sh
# JDK 11+, a host org.json jar (not android.jar), and Xcode on macOS. No device or server needed.
set -euo pipefail
cd "$(dirname "$0")/.."

out="${BUILD_DIR:-build}/event-batch"
fixture=test/native/event_batch.json
if [[ -z "${JSON_JAR:-}" ]]; then
    for jar in "${GRADLE_USER_HOME:-$HOME/.gradle}"/caches/modules-2/files-2.1/org.json/json/*/*/json-*.jar; do
        if [[ -f "$jar" && "$jar" != *-sources.jar && "$jar" != *-javadoc.jar ]]; then
            JSON_JAR="$jar"
        fi
    done
fi
: "${JSON_JAR:?Set JSON_JAR to an org.json jar, version 20180813 or newer}"

javac -encoding UTF-8 -cp "$JSON_JAR" -d "$out" \
    android/countly-sdk-android/sdk/src/main/java/ly/count/android/sdk/EventBatch.java \
    test/native/EventBatchTest.java
java -ea -cp "$out:$JSON_JAR" ly.count.android.sdk.EventBatchTest "$fixture"
echo "Android event contract passed"

if [[ "$OSTYPE" == darwin* ]]; then
    sdk=ios/countly_flutter/Sources/countly_flutter/countly-sdk-ios
    xcrun clang -fobjc-arc -framework Foundation -I"$sdk" "$sdk/CountlyEventBatch.m" \
        test/native/CountlyEventBatchTest.m -o "$out/CountlyEventBatchTest"
    "$out/CountlyEventBatchTest" "$fixture"
    echo "iOS event contract passed"
fi
