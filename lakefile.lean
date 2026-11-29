import Lake
open Lake DSL

package «lean-posix»

/-- The bindings, `Posix.*`: C functions of `c/*.c`, linked from `leanposixc`. -/
@[default_target]
lean_lib Posix

/-- The macOS SDK's path, from `xcrun --show-sdk-path`, and a trace of it, its
build version and the effective deployment target, so another SDK or target
compiles and links again. The target is asked of the compiler (the macro
`__ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__` it predefines for that SDK, in
this environment), so it covers `MACOSX_DEPLOYMENT_TARGET` and, when that is
unset, the default the compiler derives from the SDK and the host's macOS
version. Fails when the compiler predefines no such macro. -/
def macSdk : JobM (String × JobM BuildTrace) := do
  let lean ← getLeanInstall
  let xcrun (arg : String) : JobM String := do
    return (← captureProc { cmd := "xcrun", args := #[arg] }).trimAscii.toString
  let sdk ← xcrun "--show-sdk-path"
  let sdkBuild ← xcrun "--show-sdk-build-version"
  let macros ← captureProc
    { cmd := lean.cc.toString, args := #["-isysroot", sdk, "-dM", "-E", "-x", "c", "/dev/null"] }
  let some deploymentTarget := (macros.splitOn "\n").find?
      (·.startsWith "#define __ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__ ")
    | error s!"{lean.cc} predefines no macOS deployment target for the SDK {sdk}"
  return (sdk, do
    addPureTrace s!"{sdk} {sdkBuild}" "macOS SDK"
    addPureTrace deploymentTarget "macOS deployment target"
    getLeanTrace)

/-- `c/*.c`, compiled with the Lean toolchain's clang against the macOS SDK (Xcode
or the Command Line Tools, found by `xcrun --show-sdk-path` at build time) and
Lean's headers, every warning an error: `c/term.c`, `c/kqueue.c`, `c/pty.c`,
`c/fd.c`, `c/lock.c`, `c/process.c` and `c/spawn.c`, the bindings of
`Posix/Term.lean`, `Posix/Kqueue.lean`, `Posix/Pty.lean`, `Posix/Fd.lean`,
`Posix/Lock.lean`, `Posix/Process.lean` and `Posix/Spawn.lean`. Their
`_Static_assert`s of the errnos `Posix/` writes as numbers fail the build when
the SDK's differ. The SDK's path and build version and the effective deployment
target are part of each object's trace (`macSdk`), so another SDK or deployment
target compiles and checks them again; so is every header of `c/`, so a changed
one compiles them again too. A default target, so `lake build` checks them
too; Lake links this library into every executable of a package that requires
lean-posix. -/
@[default_target]
extern_lib leanposixc pkg := do
  let lean ← getLeanInstall
  let (sdk, sdkTrace) ← macSdk
  let weakArgs := #["-I", lean.includeDir.toString, "-I", (lean.includeDir / "clang").toString,
    "-isysroot", sdk]
  let traceArgs := #["-O2", "-fPIC", "-Wall", "-Wextra", "-Werror"]
  let dir := pkg.dir / "c"
  let files := (← dir.readDir).qsort (·.fileName < ·.fileName)
  let srcs := files.filter (·.fileName.endsWith ".c")
  let headers := files.filter (·.fileName.endsWith ".h")
  let depTrace : JobM BuildTrace := do
    for header in headers do
      addPureTrace header.fileName
      addTrace (← computeTrace (TextFilePath.mk header.path))
    sdkTrace
  let objs ← srcs.mapM fun src => do
    buildO (pkg.buildDir / "c" / ((src.fileName.dropEnd 2).toString ++ ".o")) (← inputTextFile src.path)
      weakArgs traceArgs lean.cc depTrace
  buildStaticLib (pkg.staticLibDir / nameToStaticLib "leanposixc") objs

/-- `lean-posix-ctty`, the helper through which `Posix.trySpawn ... (ctty := true)`
starts a program on a controlling terminal, and `(record := some fd)` one that
records its identity first (`helper/ctty.c`, which states its protocol;
`docs/decisions/0001-ctty-helper.md`, `0002-spawn-record.md`): a C executable linked with
libSystem only, compiled and linked with the Lean toolchain's clang and its own
compiler headers (`stdbool.h`, which `libproc.h` includes) against the macOS SDK,
every warning an error. It is written to the bin directory of the
workspace's root package (by default its `.lake/build/bin`), next to that
package's executables, where `trySpawn` looks for it (next to `IO.appPath`). An
executable of any other package of the workspace, built into that package's own
bin directory, does not find it there. A package that spawns with `ctty` or
`record` builds it (`lake build lean-posix/lean-posix-ctty`, or through `needs`)
and puts it next to its executables, copying it there when they are elsewhere. A
default target here, and needed by `tests`. -/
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

/-- `lean-posix-term-threads`, each op of `c/term.c` from two threads under
ThreadSanitizer (`Tests/term_threads.c`), for `tests` only: both files compiled
and linked with Apple's clang (`xcrun --find clang`, Xcode's or the Command
Line Tools') against the SDK, as the Lean toolchain's has no ThreadSanitizer runtime, against
Lean's headers and shared runtime, every warning an error. -/
target «lean-posix-term-threads» pkg : System.FilePath := do
  let lean ← getLeanInstall
  let (sdk, sdkTrace) ← macSdk
  let xcrun (args : Array String) : JobM String := do
    return (← captureProc { cmd := "xcrun", args }).trimAscii.toString
  let clang : System.FilePath := ← xcrun #["--find", "clang"]
  let clangVersion ← xcrun #["clang", "--version"]
  let flags := #["-fsanitize=thread", "-isysroot", sdk]
  let trace : JobM BuildTrace := do
    addPureTrace clangVersion "SDK clang"
    addTrace (← computeTrace (TextFilePath.mk (pkg.dir / "c" / "cstr.h")))
    sdkTrace
  let objs ← #["Tests/term_threads.c", "c/term.c"].mapM fun src => do
    let name := (System.FilePath.mk src).fileStem.getD src
    buildO (pkg.buildDir / "test" / "tsan" / (name ++ ".o")) (← inputTextFile (pkg.dir / src))
      #["-I", lean.includeDir.toString]
      (flags ++ #["-g", "-O1", "-Wall", "-Wextra", "-Werror"]) clang trace
  let exe := pkg.binDir / "lean-posix-term-threads"
  (Job.collectArray objs).mapM fun os => do
    addTrace (← trace)
    addPlatformTrace
    let runtime := lean.leanLibDir.toString
    buildFileUnlessUpToDate' exe (compileExe exe (os.map (·.toString) ++ flags ++
      #["-L", runtime, "-lleanshared", s!"-Wl,-rpath,{runtime}"]) clang)
    return exe

/-- `macSdk`'s trace, with `c/uniqid.h`: for the tests' objects that include it. -/
def withUniqid (pkg : NPackage n) (sdkTrace : JobM BuildTrace) : JobM BuildTrace := do
  addTrace (← computeTrace (TextFilePath.mk (pkg.dir / "c" / "uniqid.h")))
  sdkTrace

/-- `lean-posix-term-job`, the tests' C harness (`Tests/term_job.c`), which stops
and continues a full-screen job on a pty as a shell does, and says the signal
actions and mask a spawned child starts with (`signals`): built like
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
send one a signal inside `execResume`, into the ctty helper to end it at its
`execve`, into `tests spawn-record` and `tests spawn-orphan` to refuse a watch, hold
the wait for an exec, end or replace the caller there, or hold the helper as it
publishes its record, into `tests spawn-held` to hold the
helper before its greeting or there, into `tests spawn-lock` to hold a `pipe` or
a `posix_spawn` and watch the lock, into `tests drain-steal`, to read
beside a drain, into `tests pread-eintr`, to interrupt `pread`, into `tests
size-hint`, to change the size `fstat` gives and shorten or fail a `pread`, into
`tests once-hooks`, `tests once-gone` and `tests
unreaped-refused`, to interrupt single reads, writes and waits, end a child once
its end is waited for or before its exit is watched, or refuse that watch, into
`tests kill-faults`, to fail `killSession`'s calls, into
`tests exec-no-memory`, to fail `exec`'s allocation, into `tests
dup-spawn`, to start a child as soon as `dupPrivate`'s copy exists, into `tests
watch-refused`, to fail one of `watchSession`'s registrations, into `tests
next-event-signal`, to say that a `kevent` wait was interrupted, and into `tests
short-pidinfo`, to give `processStart` a short `proc_pidinfo` result
(`Tests/exec_signal.c`), for `tests` only. -/
target «lean-posix-exec-signal» pkg : System.FilePath := do
  let lean ← getLeanInstall
  let (sdk, sdkTrace) ← macSdk
  let obj ← buildO (pkg.buildDir / "test" / "exec_signal.o") (← inputTextFile (pkg.dir / "Tests" / "exec_signal.c"))
    #["-I", (lean.includeDir / "clang").toString, "-isysroot", sdk] #["-O2", "-fPIC", "-Wall", "-Wextra", "-Werror"]
    lean.cc (withUniqid pkg sdkTrace)
  let lib := pkg.binDir / "lean-posix-exec-signal.dylib"
  obj.mapM fun o => do
    addTrace (← sdkTrace)
    addPlatformTrace
    buildFileUnlessUpToDate' lib (compileSharedLib lib #[o.toString, "-isysroot", sdk] lean.cc)
    return lib

/-- `Tests/support.c`, the externs of `Tests/Main.lean` on signal actions and
masks, a descriptor's flags, a stale `errno`, a pid version and the run's watchdog and supervisor: an object compiled like `leanposixc`'s, linked into `tests`
only. -/
target «lean-posix-test-support» pkg : System.FilePath := do
  let lean ← getLeanInstall
  let (sdk, sdkTrace) ← macSdk
  buildO (pkg.buildDir / "test" / "support.o") (← inputTextFile (pkg.dir / "Tests" / "support.c"))
    #["-I", lean.includeDir.toString, "-I", (lean.includeDir / "clang").toString, "-isysroot", sdk]
    #["-O2", "-fPIC", "-Wall", "-Wextra", "-Werror"] lean.cc (withUniqid pkg sdkTrace)

/-- `lake test`: each binding against the system it binds. It needs every default
target, so that `lake test` alone, the check `.rr2/check` runs, also builds what
`lake build` builds; a new default target goes into `needs` too. -/
@[test_driver]
lean_exe tests where
  srcDir := "Tests"
  root := `Main
  moreLinkObjs := #[«lean-posix-test-support»]
  needs := #[Posix, leanposixc, «lean-posix-ctty», «lean-posix-term-job», «lean-posix-exec-signal»,
    «lean-posix-term-threads»]

/-- `lake exe spawnstress ROUNDS SPAWNS THREADS`: a diagnostic stress run of
`trySpawn` while other threads call into libSystem, not a test
(`Diag/SpawnStress.lean`). -/
lean_exe spawnstress where
  srcDir := "Diag"
  root := `SpawnStress
