lakefile: with no MACOSX_DEPLOYMENT_TARGET, the host's macOS version is in no trace of the C objects

Question: should `macSdk` trace the host's macOS version when MACOSX_DEPLOYMENT_TARGET is unset?
Options: trace the compiler's effective deployment target | leave the host version untraced and say so in README

Found by fable in consult round 20261128-202344-eb39 on item rrorao, whose change (commit d2c2522463ca3ad08837425200e793661d3571f9) traces the variable's value only. With the variable unset, the toolchain's clang takes the host's version as the deployment target when the SDK is newer than the host. Checked on that commit, host macOS 27.2: `clang -isysroot <fake SDK of version 99.0> -c e.c -###` (variable and SDKROOT unset) printed the triple `arm64-apple-macosx27.2.0`, and with a fake 14.0 SDK `arm64-apple-macosx14.0.0`.

Consequence, inferred and not run: `.lake` objects built on a newer macOS and used with the same SDK build on an older one (a copied or shared build directory, a downgrade) are not compiled again, keep the newer minimum version and may name `posix_spawn_file_actions_addfchdir`, which macOS before 26 lacks; the availability check in `c/abi.c` and `c/spawn.c` does not run again. An in-place OS upgrade leaves objects with an older target.

Check for the first option: the effective target can be asked of the compiler (`__ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__` in `clang -isysroot <sdk> -dM -E -x c /dev/null`), and the objects' trace changes when it does.
