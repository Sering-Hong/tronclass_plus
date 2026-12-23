# From the project root run "source tool/dev-env.sh" in a dedicated shell.
export D="${CAMPUS_DEV_ROOT:-/data/campus-plus-dev}"
export PUB_CACHE="$D/pub" ANDROID_HOME="$D/android" ANDROID_USER_HOME="$D/android-user"
export GRADLE_USER_HOME="$D/gradle" RUSTUP_HOME="$D/rustup" CARGO_HOME="$D/cargo"
export TMPDIR="$D/tmp" HOME="$D/home" FLUTTER_SUPPRESS_ANALYTICS=true
export PATH="$D/flutter/bin:$D/cargo/bin:$D/android/platform-tools:$PATH"
