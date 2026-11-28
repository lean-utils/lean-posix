import Lake
open Lake DSL

package «lean-posix»

/-- The bindings, `Posix.*`: C functions of `c/*.c`, linked from `leanposixc`. -/
@[default_target]
lean_lib Posix

/-- The macOS SDK's path, from `xcrun --show-sdk-path`, and a trace of it and its
build version, so another SDK compiles again. -/
def macSdk : JobM (String × JobM BuildTrace) := do
  let xcrun (arg : String) : JobM String := do
    return (← captureProc { cmd := "xcrun", args := #[arg] }).trimAscii.toString
  let sdk ← xcrun "--show-sdk-path"
  let sdkBuild ← xcrun "--show-sdk-build-version"
  return (sdk, do addPureTrace s!"{sdk} {sdkBuild}" "macOS SDK"; getLeanTrace)

/-- `c/*.c`, compiled with the Lean toolchain's clang against the macOS SDK (Xcode
or the Command Line Tools, found by `xcrun --show-sdk-path` at build time) and
Lean's headers, every warning an error: `c/term.c`, `c/kqueue.c`, `c/pty.c`,
`c/fd.c`, `c/lock.c`, `c/process.c` and `c/spawn.c`, the bindings of
`Posix/Term.lean`, `Posix/Kqueue.lean`, `Posix/Pty.lean`, `Posix/Fd.lean`,
`Posix/Lock.lean`, `Posix/Process.lean` and `Posix/Spawn.lean`, and `c/abi.c`, which
links nothing and fails the build when a
number or struct layout an inline expression writes by hand differs from the
SDK's. The SDK's path and build version are part of each object's trace, so
another SDK compiles and checks them again. A default target, so `lake build`
checks them too; Lake links this library into every executable of a package that
requires lean-posix. -/
@[default_target]
extern_lib leanposixc pkg := do
  let lean ← getLeanInstall
  let (sdk, sdkTrace) ← macSdk
  let weakArgs := #["-I", lean.includeDir.toString, "-I", (lean.includeDir / "clang").toString,
    "-isysroot", sdk]
  let traceArgs := #["-O2", "-fPIC", "-Wall", "-Wextra", "-Werror"]
  let dir := pkg.dir / "c"
  let srcs := ((← dir.readDir).filter (·.fileName.endsWith ".c")).qsort (·.fileName < ·.fileName)
  let objs ← srcs.mapM fun src => do
    buildO (pkg.buildDir / "c" / ((src.fileName.dropEnd 2).toString ++ ".o")) (← inputTextFile src.path)
      weakArgs traceArgs lean.cc sdkTrace
  buildStaticLib (pkg.staticLibDir / nameToStaticLib "leanposixc") objs

/-- `lean-posix-ctty`, the helper through which `Posix.trySpawn ... (ctty := true)`
starts a program on a controlling terminal, and `(record := some fd)` one that
records its identity first (`helper/ctty.c`, which states its protocol;
`docs/decisions/0001-ctty-helper.md`, `0002-spawn-record.md`): a C executable linked with
libSystem only, compiled and linked with the Lean toolchain's clang and its own
compiler headers (`stdbool.h`, which `libproc.h` includes) against the macOS SDK,
every warning an error. It is written to the bin directory of the
workspace's root package, `.lake/build/bin`, next to that package's executables,
where `trySpawn` looks for it (next to `IO.appPath`). A package that spawns with
`ctty` or `record` builds it (`lake build lean-posix/lean-posix-ctty`, or through `needs`) and
installs it next to its executables. A default target here, and needed by
`tests`. -/
@[default_target]
target «lean-posix-ctty» pkg : System.FilePath := do
  let lean ← getLeanInstall
  let (sdk, sdkTrace) ← macSdk
  let obj ← buildO (pkg.buildDir / "helper" / "ctty.o") (← inputTextFile (pkg.dir / "helper" / "ctty.c"))
    #["-I", (lean.includeDir / "clang").toString, "-isysroot", sdk] #["-O2", "-Wall", "-Wextra", "-Werror"]
    lean.cc sdkTrace
  let exe := (← getRootPackage).binDir / "lean-posix-ctty"
  obj.mapM fun o => do
    addTrace (← sdkTrace)
    addPlatformTrace
    buildFileUnlessUpToDate' exe (compileExe exe #[o.toString, "-isysroot", sdk] lean.cc)
    return exe

/-- `lean-posix-term-job`, the tests' C harness (`Tests/term_job.c`), which stops
and continues a full-screen job on a pty as a shell does: built like
`lean-posix-ctty`, for `tests` only. -/
target «lean-posix-term-job» pkg : System.FilePath := do
  let lean ← getLeanInstall
  let (sdk, sdkTrace) ← macSdk
  let obj ← buildO (pkg.buildDir / "test" / "term_job.o") (← inputTextFile (pkg.dir / "Tests" / "term_job.c"))
    #["-I", (lean.includeDir / "clang").toString, "-isysroot", sdk] #["-O2", "-Wall", "-Wextra", "-Werror"]
    lean.cc sdkTrace
  let exe := pkg.binDir / "lean-posix-term-job"
  obj.mapM fun o => do
    addTrace (← sdkTrace)
    addPlatformTrace
    buildFileUnlessUpToDate' exe (compileExe exe #[o.toString, "-isysroot", sdk] lean.cc)
    return exe

/-- `lean-posix-exec-signal.dylib`, which the tests insert into some jobs, to
send one a signal inside `execResume`, into `tests drain-steal`, to read
beside a drain, and into `tests kill-faults`, to fail `killSession`'s calls
(`Tests/exec_signal.c`), for `tests` only. -/
target «lean-posix-exec-signal» pkg : System.FilePath := do
  let lean ← getLeanInstall
  let (sdk, sdkTrace) ← macSdk
  let obj ← buildO (pkg.buildDir / "test" / "exec_signal.o") (← inputTextFile (pkg.dir / "Tests" / "exec_signal.c"))
    #["-I", (lean.includeDir / "clang").toString, "-isysroot", sdk] #["-O2", "-fPIC", "-Wall", "-Wextra", "-Werror"]
    lean.cc sdkTrace
  let lib := pkg.binDir / "lean-posix-exec-signal.dylib"
  obj.mapM fun o => do
    addTrace (← sdkTrace)
    addPlatformTrace
    buildFileUnlessUpToDate' lib (compileSharedLib lib #[o.toString, "-isysroot", sdk] lean.cc)
    return lib

/-- `lake test`: each binding against the system it binds. It needs every default
target, so that `lake test` alone, the check `.rr2/check` runs, also builds what
`lake build` builds; a new default target goes into `needs` too. -/
@[test_driver]
lean_exe tests where
  srcDir := "Tests"
  root := `Main
  needs := #[Posix, leanposixc, «lean-posix-ctty», «lean-posix-term-job», «lean-posix-exec-signal»]

/-- `lake exe spawnstress ROUNDS SPAWNS THREADS`: a diagnostic stress run of
`trySpawn` while other threads call into libSystem, not a test
(`Diag/SpawnStress.lean`). -/
lean_exe spawnstress where
  srcDir := "Diag"
  root := `SpawnStress
