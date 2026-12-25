import Posix

/-!
# `lake test`

Each binding against the system it binds, in a temporary directory. A failure
prints what was expected and what came; the exit status is the number of failures,
at most 255 (the kernel keeps eight bits of it, so 256 would read as 0). Most
waits here end only when the binding under test works, so the whole run has a
deadline (`deadlineSeconds`): past it a watchdog names the section that was
running on stderr and ends the run with 255, which 255 failures give too, the
temporary directory left behind. It only fails a run.

The suite (`tests suite`) runs under a supervisor (`superviseRaw`), the process
`lake test` starts: the suite's stdout and stderr are pipes the supervisor copies
to its own, so a child of the suite that goes on holds those and not the
caller's (its stdin is the caller's own), and a suite that the supervisor sees
stopped is ended as failed. The suite stays in the supervisor's process group, so
a stop of that whole group stops the supervisor too: no verdict comes until it is
continued, and it may then end the run as failed, as after a Ctrl-Z. The
supervisor ends no child of the suite; one that writes to a pipe of the run after
the supervisor's end gets EPIPE or SIGPIPE.
`tests term` and `tests term-signal` are the children the terminal tests start on
a pty, and `tests term-job` the job that `Tests/term_job.c` stops and continues.
The externs here on `struct sigaction` and `sigset_t`, a descriptor's flags, a
stale `errno`, a child's stop, the watchdog and the supervisor are in
`Tests/support.c`, with the SDK's headers.
-/

open Posix

structure T where
  bad : IO.Ref Nat

def T.check (t : T) (name : String) (ok : Bool) (detail : String := "") : IO Unit := do
  if ok then IO.println s!"ok   {name}"
  else
    IO.println s!"FAIL {name}{if detail.isEmpty then "" else s!": {detail}"}"
    t.bad.modify (· + 1)
  -- Written now: the watchdog ends the process without writing what is buffered.
  (← IO.getStdout).flush

def bytes (s : String) : ByteArray := s.toUTF8

def text (b : ByteArray) : String := (String.fromUTF8? b).getD s!"{b.toList}"

def contains (hay needle : String) : Bool := (hay.splitOn needle).length > 1

instance [BEq ε] [BEq α] : BEq (Except ε α) where
  beq
    | .ok a, .ok b => a == b
    | .error a, .error b => a == b
    | _, _ => false

/-- The deadline of the whole run, from the start of its first section. A run
took 5.4 s (2026-11-29, macOS 27.2 arm64); the rest is room for a loaded
machine. -/
def deadlineSeconds : UInt32 := 300

/-- Starts the watchdog, once in a process: a thread that, `seconds` later, writes
"FAIL watchdog: ..." with the section last named (`watchdogSection`) to stderr
and ends this process with exit status 255, after a second at the latest when the
line cannot be written. 0, or the errno of a watchdog that did not start. -/
@[extern "lean_posix_test_watchdog_start"]
opaque watchdogStart (seconds : UInt32) : IO UInt32

/-- The section the watchdog names from now on. -/
@[extern "lean_posix_test_watchdog_section"]
opaque watchdogSection (name : @& String) : IO Unit

/-- `watchdogStart`; one that did not start throws. -/
def startWatchdog (seconds : UInt32) : IO Unit := do
  let e ← watchdogStart seconds
  unless e == 0 do throw (IO.userError s!"watchdog errno {e}")

/-- The supervisor: starts the program at `self` as `self child mode`, with this
process's stdin and process group, two pipes as its stdout and stderr and no
other descriptor of the caller's, copies what arrives on the pipes to this
process's stdout and stderr (each in order; between the two the order is not
kept), or, when this process's stdout is writable and has its stderr's device and
inode, not 0 (`2>&1`), gives the child one pipe as both, which keeps the order.
It waits for the child with `waitpid`. It ends this process: with the
child's exit status; or with 255 and a line "FAIL supervisor: ..." on stderr
when the child was ended by a signal, or was stopped, in which case it is sent
SIGKILL first. No other process is signalled. After the child's end it copies
what each pipe holds when its copying thread learns of that end and does not wait
for the pipe's end, which a process the child left may put off for ever; once a
whole second passes then in which the caller accepts no byte, the rest is lost
(delay: external deadline: the caller reading the output).
Returns only the errno of a supervisor that did not start. -/
@[extern "lean_posix_test_supervise"]
opaque superviseRaw (self mode : @& String) : IO UInt32

/-- `superviseRaw` of these tests in `mode`; one that did not start throws. -/
def supervise (mode : String) : IO UInt32 := do
  let e ← superviseRaw (← IO.appPath).toString mode
  throw (IO.userError s!"supervisor errno {e}")

/-- In a program `superviseRaw` started: ends it with 255 once its supervisor is
gone, as nothing else ends it then. 0, or the errno. -/
@[extern "lean_posix_test_supervised"]
opaque supervisedRaw : IO UInt32

/-- `supervisedRaw`; a failure throws. -/
def supervised : IO Unit := do
  let e ← supervisedRaw
  unless e == 0 do throw (IO.userError s!"supervised errno {e}")

/-- What `tests floods` writes: 4 MiB, built only where it is used. -/
def flood : Thunk String := Thunk.mk fun _ => "".pushn 'f' (4 * 1024 * 1024)

/-- The supervisor over stand-ins for the suite (`tests supervise MODE`). -/
def supervisorEnds (t : T) : IO Unit := do
  let self := (← IO.appPath).toString
  let says (name mode : String) (code : UInt32) (stdout stderr : String) : IO Unit := do
    let out ← IO.Process.output { cmd := self, args := #["supervise", mode] }
    t.check name (out.exitCode == code && out.stdout == stdout && out.stderr == stderr)
      s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  says "the supervisor gives the run's exit status and what it wrote" "exits" 7
    "ok   before the exit\n" "to stderr\n"
  says "the supervisor ends a stopped run as failed" "stops" 255
    "ok   before the stop\n" "FAIL supervisor: the run was stopped by signal 17\n"
  says "the supervisor fails a run ended by a signal" "killed" 255
    "ok   before the signal\n" "FAIL supervisor: the run was ended by signal 9\n"
  -- Far more than a pipe holds.
  let out ← IO.Process.output { cmd := self, args := #["supervise", "floods"] }
  t.check "the supervisor copies all a run wrote before its end"
    (out.exitCode == 0 && out.stdout == flood.get && out.stderr.isEmpty)
    s!"{out.exitCode} {out.stdout.utf8ByteSize} of {flood.get.utf8ByteSize} {out.stderr.quote}"
  let out ← IO.Process.output { cmd := "/bin/sh", args := #["-c", "exec \"$0\" supervise exits 2>&1", self] }
  t.check "streams the caller merged keep their order"
    (out.exitCode == 7 && out.stdout == "ok   before the exit\nto stderr\n" && out.stderr.isEmpty)
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  let out ← IO.Process.output { cmd := "/bin/sh", args := #["-c", "exec \"$0\" supervise stops 2>&1", self] }
  t.check "the verdict follows the merged streams"
    (out.exitCode == 255
      && out.stdout == "ok   before the stop\nFAIL supervisor: the run was stopped by signal 17\n"
      && out.stderr.isEmpty)
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  -- The supervisor killed: the run ends too. Its stdin is held until that is seen.
  let child ← IO.Process.spawn
    { cmd := self, args := #["supervise", "waits"], stdin := .piped, stdout := .piped }
  let (hold, child) ← child.takeStdin
  let line ← child.stdout.getLine
  let name := "a run ends once its supervisor is gone"
  match line.trimAscii.toString.toNat? with
  | none => t.check name false s!"no pid: {line.quote}"
  | some pid =>
    let w ← watchExits #[pid.toUInt32]
    child.kill
    discard <| child.wait
    -- Returns only once the run ends: a run that goes on is the watchdog's failure.
    let e ← w.wait
    t.check name (e == 0) s!"errno {e}"
  hold.putStr ""

/-- The watchdog ends a program blocked in a read that never returns (`tests
watchdog`, a deadline of 1 s), with 255, naming the section, what was checked
before it already written. It runs under the supervisor (`tests supervise
watchdog`), and a child of it that holds its stderr and goes on does not keep
the output open: both streams are read to their end while that child lives, as
it ends only with the stdin held here. -/
def watchdogEnds (t : T) : IO Unit := do
  let child ← IO.Process.spawn
    { cmd := (← IO.appPath).toString, args := #["supervise", "watchdog"],
      stdin := .piped, stdout := .piped, stderr := .piped }
  let (hold, child) ← child.takeStdin
  let errTask ← IO.asTask child.stderr.readToEnd Task.Priority.dedicated
  let stdout ← child.stdout.readToEnd
  let stderr ← IO.ofExcept errTask.get
  -- The child's own line comes first: it holds the run's stderr.
  let mark := "the child holds stderr\n"
  let holds := stderr.startsWith mark
  let stderr := (stderr.drop (if holds then mark.length else 0)).toString
  let out : IO.Process.Output := { exitCode := ← child.wait, stdout, stderr }
  -- A write to a pipe without a reader fails: success shows the child alive.
  let alive ← try hold.putStr "x"; hold.flush; pure true catch _ => pure false
  t.check "a child that outlives the run and holds its stderr does not keep the output open"
    (holds && alive) s!"holds {holds} alive {alive}"
  t.check "past its deadline the watchdog ends a blocked run with 255 and names its section"
    (out.exitCode == 255 && out.stdout == "ok   before the wait\n"
      && out.stderr == "FAIL watchdog: the run passed its deadline of 1 s in section stuck\n")
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

/-- The descriptor in `r`, checked as `name`; on an errno the check fails with it
and 0xffffffff, which is no descriptor, comes back. -/
def T.fd (t : T) (name : String) (r : Except UInt32 UInt32) : IO UInt32 := do
  match r with
  | .ok d => t.check name true; return d
  | .error e => t.check name false s!"errno {e}"; return 0xffffffff

/-- `openPty`'s master and slave; on an errno the check "openPty gives a pty"
fails with it and 0xffffffff twice, which is no descriptor, comes back. -/
def T.pty (t : T) : IO (UInt32 × UInt32) := do
  match ← openPty with
  | .ok p => return p
  | .error e => t.check "openPty gives a pty" false s!"errno {e}"; return (0xffffffff, 0xffffffff)

/-- `kqOpen`'s kqueue; an errno throws. -/
def newKq : IO UInt32 := do
  match ← kqOpen with
  | .ok k => return k
  | .error e => throw (IO.userError s!"kqOpen errno {e}")

/-- `kqSetup` of `kq`; an errno throws. -/
def setupKq (kq : UInt32) : IO Unit := do
  if let .error e ← kqSetup kq then throw (IO.userError s!"kqSetup errno {e}")

/-- `watchSession`'s kqueue and `exited`; an errno throws. -/
def watched (pid fd : UInt32) (dir : Option UInt32 := none) : IO SessionWatch := do
  match ← watchSession pid fd dir with
  | .ok w => return w
  | .error e => throw (IO.userError s!"watchSession errno {e}")

/-- 1 when `fd` is open and non-blocking, 0 when open and blocking, 2 when its
flags cannot be read. -/
@[extern "lean_posix_test_nonblocking"]
opaque nonblocking (fd : UInt32) : IO UInt32

/-- The number the next descriptor opened takes, or 0xffffffff when none can be
opened. -/
@[extern "lean_posix_test_lowest_free"]
opaque lowestFreeRaw : IO UInt32

/-- The number the next descriptor opened takes; throws when none can be opened. -/
def lowestFree : IO UInt32 := do
  let d ← lowestFreeRaw
  if d == 0xffffffff then throw (IO.userError "no descriptor can be opened")
  return d

/-- Whether the kernel's `proc_pidinfo` flavor 17 and the audit token of `pid` agree
on where `c/uniqid.h` says the pid and pid version are: 0; else 1 for a reply of
another size, 2 for no token, 3 and 4 for another pid and another version. -/
@[extern "lean_posix_test_pid_version_layout"]
opaque pidVersionLayout (pid : UInt32) : IO UInt32

/-- `processStart`'s raw result when `errno` was left at `stale` before it. -/
@[extern "lean_posix_test_process_start_after"]
opaque processStartAfter (pid stale : UInt32) : IO UInt64

def sayErrno : Except UInt32 α → String
  | .ok _ => "ok"
  | .error e => toString e

/-- `nextEvent`'s event; an errno throws. -/
def event (kq : UInt32) : IO UInt32 := do
  match ← nextEvent kq with
  | .ok e => return e
  | .error e => throw (IO.userError s!"nextEvent errno {e}")

/-- Up to `n` events of the kqueue of `watchSession`, until `stop` is one. -/
def eventsUntil (kq : UInt32) (stop : UInt32) : Nat → IO (List UInt32)
  | 0 => return []
  | n + 1 => do
    let e ← event kq
    if e == stop then return [e] else return e :: (← eventsUntil kq stop n)

/-- A copy of `fd` at the lowest free number from 200 up (F_DUPFD, 0 on macOS),
so over no descriptor in use, or 0xffffffff, which is no descriptor. Closed, its
number stays free: an open takes the lowest free one. -/
@[extern c inline "({ extern int fcntl(int, int, ...); lean_io_result_mk_ok(lean_box_uint32((uint32_t)fcntl((int)#1, 0, 200))); })"]
opaque highCopy (fd : UInt32) : IO UInt32

/-- libc's `strerror` of `errno`, its pointer kept. -/
@[extern "lean_posix_test_strerror_hold"]
opaque strerrorHold (errno : UInt32) : IO Unit

/-- What the pointer `strerrorHold` kept says now. -/
@[extern "lean_posix_test_strerror_held"]
opaque strerrorHeld : IO String

/-- `strerror` of numbers libc does not know, whose text macOS's `strerror(3)`
writes into one static buffer. -/
def strerrorOwnText (t : T) : IO Unit := do
  -- The interleaving a shared buffer breaks: a text held from it, then a call here.
  strerrorHold 65537
  let ours ← strerror 65536
  let held ← strerrorHeld
  t.check "strerror of an unknown number says it, and leaves another's text of libc's strerror as it was"
    (ours == "Unknown error: 65536" && held == "Unknown error: 65537") s!"{ours.quote} {held.quote}"
  t.check "strerror reads a number of 2^31 or more as negative"
    ((← strerror 0xffffffff) == "Unknown error: -1")
  -- A diagnostic stress loop, not the regression test (that is the check above):
  -- two threads, each given its own number's text. Nothing here makes their
  -- calls overlap.
  let wrong (n : UInt32) : IO Nat := do
    let mut bad := 0
    for _ in [0:10000] do
      if (← strerror n) != s!"Unknown error: {n}" then bad := bad + 1
    return bad
  let one ← IO.asTask (wrong 65536) .dedicated
  let two ← IO.asTask (wrong 65537) .dedicated
  let a ← IO.ofExcept one.get
  let b ← IO.ofExcept two.get
  t.check "strerror on two threads gives each its own number" (a == 0 && b == 0) s!"{a} {b}"

def fds (t : T) (dir : System.FilePath) : IO Unit := do
  let file := dir / "f"
  IO.FS.writeFile file "0123456789"
  t.check "readAt reads from an offset" (text (← readAt file.toString 2 3) == "234")
  t.check "readAt past the end is empty" ((← readAt file.toString 20 3).size == 0)
  t.check "readAt of no file is empty" ((← readAt (dir / "none").toString 0 3).size == 0)
  let h ← IO.FS.Handle.mk file .read
  let fd ← handleFd h
  let r1 := text (← read fd 4)
  t.check "read reads at most n bytes" (r1 == "0123") r1.quote
  let d ← t.fd "dupPrivate gives a copy" (← dupPrivate fd)
  let r2 := text (← read d 2)
  t.check "dupPrivate shares the offset" (r2 == "45") r2.quote
  -- It reads first, so the copy was there to close.
  let high ← highCopy d
  close d
  let r3 := text (← read high 1)
  close high
  let r4 := text (← read high 2)
  t.check "read of a closed descriptor is empty" (r3 == "6" && r4 == "") s!"{r3.quote} {r4.quote}"
  for n in [(0x80000000 : USize), 0 - 1] do
    let (pr, pw) ← Posix.pipe
    let wrote ← writeAll pw (bytes "abc")
    -- Closed first: a read of an empty pipe then ends instead of waiting.
    close pw
    let got := text (← read pr n)
    close pr
    t.check s!"read of {n} bytes, more than macOS reads at once, gives what is there"
      (wrote == 0 && got == "abc") s!"{wrote} {got.quote}"
  t.check "isatty of a file is false" (!(← isatty fd))
  -- The handle's last reference closes its descriptor: it is kept until here.
  discard h.isTty
  t.check "strerror says what ENOENT means" ((← strerror 2) == "No such file or directory")
  strerrorOwnText t
  t.check "setTimes sets a file's times" ((← setTimes file.toString 1700000000123) == 0)
  let mt := (← file.metadata).modified
  t.check "to the millisecond" (mt.sec == 1700000000 && mt.nsec == 123000000) s!"{mt.sec} {mt.nsec}"
  t.check "setTimes of no file is its errno" ((← setTimes (dir / "none").toString 0) == 2)

/-- The device and inode of `path` as `stat(1)` says them. -/
def statId (path : System.FilePath) : IO (UInt32 × UInt64) := do
  let out ← IO.Process.output { cmd := "/usr/bin/stat", args := #["-f", "%d %i", path.toString] }
  match (out.stdout.trimAscii.toString.splitOn " ").map String.toNat? with
  | [some d, some i] => return (d.toUInt32, i.toUInt64)
  | _ => throw (IO.userError s!"stat said {out.stdout.quote}")

def fileAt (t : T) (dir : System.FilePath) : IO Unit := do
  let file := dir / "log"
  IO.FS.writeFile file "0123456789"
  let id0 ← statId file
  let some a := (← readFileAt file 2 3).toOption
    | t.check "readFileAt of a file reads it" false
  t.check "readFileAt reads from an offset" (text a.bytes == "234") (text a.bytes).quote
  t.check "with the file's size" (a.size == 10) s!"{a.size}"
  t.check "with its device and inode" ((a.dev, a.ino) == id0) s!"{(a.dev, a.ino)} {id0}"
  let h ← IO.FS.Handle.mk file .append
  h.putStr "abc"
  h.flush
  let some b := (← readFileAt file 10 100).toOption
    | t.check "readFileAt of an appended file reads it" false
  t.check "appended: the same file, grown, its new bytes"
    ((b.dev, b.ino) == id0 && b.size == 13 && text b.bytes == "abc") s!"{b.size} {text b.bytes}"
  IO.FS.writeFile file "01"
  let some c := (← readFileAt file 10 100).toOption
    | t.check "readFileAt of a truncated file reads it" false
  t.check "truncated in place: the same file, smaller than the offset, no bytes"
    ((c.dev, c.ino) == id0 && c.size == 2 && c.bytes.size == 0) s!"{c.size} {c.bytes.size}"
  let other := dir / "log.new"
  IO.FS.writeFile other "replaced, longer"
  let id1 ← statId other
  IO.FS.rename other file
  let some d := (← readFileAt file 0 8).toOption
    | t.check "readFileAt of a replaced file reads it" false
  t.check "replaced by rename: another inode, the new file's size and bytes"
    (d.ino != a.ino && (d.dev, d.ino) == id1 && d.size == 16 && text d.bytes == "replaced")
    s!"{(d.dev, d.ino)} {id1} {d.size} {text d.bytes}"
  let none_ ← readFileAt (dir / "none") 0 3
  t.check "readFileAt of no file is noSuchFile"
    (match none_ with | .error e => e == noSuchFile | .ok _ => false)
  let isDir ← readFileAt dir 0 3
  t.check "readFileAt of a directory is EISDIR"
    (match isDir with | .error e => e == 21 | .ok _ => false)

/-- `readAt` and `readFileAt` asked for 2^31 bytes or more: of a small file they
give what it holds from the offset. Reads of 4 bytes show that a device, whose
size says nothing, is not bounded by it. `sizeHints` checks the room a read of a
file allocates. -/
def hugeReads (t : T) (dir : System.FilePath) : IO Unit := do
  let huge : USize := (1 : USize) <<< 62
  let max : USize := 0 - 1
  let file := dir / "huge"
  IO.FS.writeFile file "0123456789"
  for n in [(0x80000000 : USize), huge, max] do
    let r := text (← readAt file.toString 2 n)
    t.check "readAt of a huge n reads what the file holds" (r == "23456789") r.quote
    for (what, path, offset) in [("past the end", file.toString, (20 : UInt64)),
        ("at the largest offset", file.toString, 0 - 1),
        ("of no file", (dir / "none").toString, 0),
        ("of a path with a NUL byte", file.toString ++ "\x00", 0),
        ("of a directory", dir.toString, 0)] do
      t.check s!"readAt of a huge n {what} is empty" ((← readAt path offset n).size == 0)
    let some a := (← readFileAt file 2 n).toOption
      | t.check "readFileAt of a huge n reads the file" false
    t.check "readFileAt of a huge n reads what the file holds"
      (text a.bytes == "23456789" && a.size == 10) s!"{a.size} {text a.bytes}"
    for offset in [(20 : UInt64), 0x4000000000000000, 0x7ffffffffffffffe, 0 - 1] do
      let r ← readFileAt file offset n
      t.check "readFileAt of a huge n past the end is empty"
        (match r with | .ok f => f.bytes.size == 0 && f.size == 10 | .error _ => false)
    let r ← readFileAt (dir / "none") 0 n
    t.check "readFileAt of a huge n of no file is noSuchFile"
      (match r with | .error e => e == noSuchFile | .ok _ => false)
    let r ← readFileAt dir 0 n
    t.check "readFileAt of a huge n of a directory is EISDIR"
      (match r with | .error e => e == 21 | .ok _ => false)
  let z ← readAt "/dev/zero" 0 4
  t.check "readAt of a device is not bounded by its size" (z.data == #[0, 0, 0, 0]) s!"{z.data}"
  let r ← readFileAt "/dev/zero" 0 4
  t.check "nor is readFileAt of one, whose size is raised to the end of the bytes"
    (match r with | .ok f => f.bytes.data == #[0, 0, 0, 0] && f.size == 4 | .error _ => false)
  t.check "readAt of a huge n of a device past every end is empty"
    ((← readAt "/dev/zero" (0 - 1) huge).size == 0)
  let r ← readFileAt "/dev/zero" (0 - 1) huge
  t.check "so is readFileAt of one"
    (match r with | .ok f => f.bytes.size == 0 | .error _ => false)
  let r ← readFileAt dir (0 - 1) huge
  t.check "readFileAt of a directory past every end is EISDIR"
    (match r with | .error e => e == 21 | .ok _ => false)
  let r ← readFileAt "/dev/null" 0 huge
  t.check "readFileAt of a huge n of an empty device is empty"
    (match r with | .ok f => f.bytes.size == 0 | .error _ => false)
  let fifo := (dir / "fifo").toString
  let made ← IO.Process.output { cmd := "/usr/bin/mkfifo", args := #[fifo] }
  t.check "a FIFO is made" (made.exitCode == 0) made.stderr
  -- Open for both: neither this open nor the reads' wait for a writer.
  let writer ← IO.FS.Handle.mk fifo .readWrite
  t.check "readAt of a huge n of a FIFO is empty" ((← readAt fifo 0 huge).size == 0)
  let r ← readFileAt fifo 0 huge
  t.check "readFileAt of a huge n of a FIFO is ESPIPE"
    (match r with | .error e => e == 29 | .ok _ => false)
  discard writer.isTty
  -- Sparse: 2^31 + 10 bytes that take no room.
  let big := (dir / "sparse").toString
  let size := 2147483658
  let made ← IO.Process.output
    { cmd := "/bin/dd", args := #["if=/dev/null", s!"of={big}", "bs=1", s!"seek={size}"] }
  t.check "a file of more than 2^31 bytes is made" (made.exitCode == 0) made.stderr
  -- The two reads below fill 2 GiB each, one after the other.
  let atOnce := 2147483647
  let got := (← readAt big 0 huge).size
  t.check "readAt of more than macOS reads at once gives 2^31-1 bytes" (got == atOnce) s!"{got}"
  let r ← readFileAt big 0 huge
  t.check "so does readFileAt"
    (match r with | .ok f => f.bytes.size == atOnce && f.size == size.toUInt64 | .error _ => false)
  let r ← readFileAt big (size - 3).toUInt64 huge
  t.check "the end of such a file is read with a huge n"
    (match r with | .ok f => f.bytes.data == #[0, 0, 0] && f.size == size.toUInt64 | .error _ => false)

/-- `tests fifo-read FIFO`: `readAt` and `readFileAt` of a FIFO without a writer
and of a pty's slave. In a process of its own, whose watchdog ends it when an
open waits, and which leads no session, so the slave cannot become its
controlling terminal. -/
def fifoRead (fifo : String) : IO UInt32 := do
  watchdogSection "reading a FIFO without a writer"
  startWatchdog 60 -- delay: test deadline: this child, whose opens wait for ever when they block
  IO.println s!"{(← readAt fifo 0 8).size} {sayErrno (← readFileAt fifo 0 8)}"
  let .ok (master, slave) ← openPty | return 2
  let .ok name ← ttyName slave | return 3
  IO.println s!"{(← readAt name 0 8).size} {sayErrno (← readFileAt name 0 8)}"
  close slave; close master
  return 0

/-- `tests pread-eintr FILE`, run with `Tests/exec_signal.c`'s hooks inserted,
which interrupt the first `pread` of each of its two reads. -/
def preadEintr (file : String) : IO Unit := do
  let r := text (← readAt file 2 3)
  match ← readFileAt file 2 3 with
  | .ok f => IO.println s!"{r} {text f.bytes}"
  | .error e => IO.println s!"{r} errno {e}"

/-- Reads by path that wait for no writer, and go on past EINTR. -/
def pathReads (t : T) (dir : System.FilePath) : IO Unit := do
  let self := (← IO.appPath).toString
  let fifo := (dir / "lonely").toString
  let made ← IO.Process.output { cmd := "/usr/bin/mkfifo", args := #[fifo] }
  t.check "a FIFO without a writer is made" (made.exitCode == 0) made.stderr
  let out ← IO.Process.output { cmd := self, args := #["fifo-read", fifo] }
  t.check "readAt and readFileAt do not wait for a FIFO's writer: none and ESPIPE; of a terminal, none and ENXIO"
    (out.exitCode == 0 && out.stdout == "0 29\n0 6\n") s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  let file := dir / "interrupted"
  IO.FS.writeFile file "0123456789"
  let lib := ((← IO.appPath).parent.getD ".") / "lean-posix-exec-signal.dylib"
  let out ← IO.Process.output
    { cmd := self, args := #["pread-eintr", file.toString],
      env := #[("DYLD_INSERT_LIBRARIES", some lib.toString), ("LEAN_POSIX_TEST_EINTR_PREAD", some "1")] }
  t.check "readAt and readFileAt go on past EINTR"
    (out.exitCode == 0 && out.stdout == "234 234\n"
      && out.stderr == "probe: pread interrupted\nprobe: pread interrupted\n")
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

/-- The bytes of the file `sizeHints` reads: each a hash of its position, so that
bytes read from the wrong place do not pass for the right ones. -/
def hintBytes : ByteArray :=
  ⟨(Array.range 20000).map fun (i : Nat) =>
    let x : UInt64 := UInt64.ofNat i * 0x9E3779B97F4A7C15
    (((x ^^^ (x >>> 29)) * 0xBF58476D1CE4E5B9) >>> 56).toUInt8⟩

/-- The room a byte array was allocated with (`Tests/support.c`). -/
@[extern "lean_posix_test_capacity"]
opaque capacity (bytes : @& ByteArray) : USize

/-- `tests size-hint at|file FILE OFFSET N`, run with `Tests/exec_signal.c`'s
hooks inserted: one `readAt`, which says how many bytes it gave, or one
`readFileAt`, which says the size and that, or its errno; then whether the bytes
are `hintBytes`' from `OFFSET`, and the room their array has. -/
def sizeHint (how file : String) (offset n : Nat) : IO Unit := do
  let said (b : ByteArray) : String :=
    s!"{b.size} {b.data == (hintBytes.extract offset (offset + b.size)).data} {capacity b}"
  if how == "at" then
    IO.println (said (← readAt file offset.toUInt64 n.toUSize))
  else
    match ← readFileAt file offset.toUInt64 n.toUSize with
    | .ok f => IO.println s!"{f.size} {said f.bytes}"
    | .error e => IO.println s!"errno {e}"

/-- Reads of a regular file whose size, as `fstat` gives it here, may not be what
it holds, and whose `pread`s are short, interrupted or failed: what they give, and
the room they allocate for it. -/
def sizeHints (t : T) (dir : System.FilePath) : IO Unit := do
  let self := (← IO.appPath).toString
  let file := (dir / "hinted").toString
  IO.FS.writeBinFile file hintBytes
  let lib := ((← IO.appPath).parent.getD ".") / "lean-posix-exec-signal.dylib"
  let all := 1 <<< 62
  let sized := "probe: size changed\n"
  let short := "probe: pread shortened\n"
  let failed := "probe: pread failed\n"
  -- The size `fstat` gives, the most a `pread` is asked, the `pread` that fails.
  let cases : List (Option Nat × Option Nat × Option String × String × Nat × Nat × String × String) := [
    (some 0, none, none, "at", 0, all, "20000 true 32768", sized),
    (some 0, none, none, "file", 0, all, "20000 20000 true 32768", sized),
    (some 0, none, none, "file", 5, all, "20000 19995 true 32768", sized),
    (some 0, none, none, "at", 0, 10000, "10000 true 10000", sized),
    (some 0, none, none, "file", 5, 10000, "10005 10000 true 10000", sized),
    (some 0, none, none, "file", 0, 4096, "4096 4096 true 4096", sized),
    (some 0, none, none, "file", 0, 4097, "4097 4097 true 4097", sized),
    (some 19999, none, none, "at", 0, all, "20000 true 39998", sized),
    (some 19999, none, none, "file", 0, all, "20000 20000 true 39998", sized),
    (some 19999, none, none, "file", 0, 20000, "20000 20000 true 20000", sized),
    (some 10, none, none, "file", 30000, all, "10 0 true 4096", sized),
    (none, none, none, "at", 5000, all, "15000 true 15000", ""),
    (none, none, none, "file", 5000, all, "20000 15000 true 15000", ""),
    (none, none, none, "at", 0x7fffffffffffffff, all, "0 true 0", ""),
    (none, none, none, "file", 0x7fffffffffffffff, all, "20000 0 true 0", ""),
    (none, some 7, none, "at", 0, all, "20000 true 20000", short),
    (none, some 7, none, "file", 0, all, "20000 20000 true 20000", short),
    (none, some 7, none, "file", 3, 100, "20000 100 true 100", short),
    (none, some 7, some "2:4", "at", 0, all, "20000 true 20000", short ++ failed),
    (none, some 7, some "2:4", "file", 0, all, "20000 20000 true 20000", short ++ failed),
    -- The second `pread` here is the one past a full array.
    (some 0, none, some "2:4", "file", 0, all, "20000 20000 true 32768", sized ++ failed),
    (none, some 7, some "3:5", "at", 0, all, "14 true 20000", short ++ failed),
    (none, some 7, some "3:5", "file", 0, all, "20000 14 true 20000", short ++ failed),
    (some 0, none, some "2:5", "file", 0, all, "4096 4096 true 4096", sized ++ failed),
    (none, none, some "1:5", "at", 0, all, "0 true 0", failed),
    (none, none, some "1:5", "file", 0, all, "errno 5", failed)]
  for (size, most, fail, how, offset, n, out, err) in cases do
    let r ← IO.Process.output
      { cmd := self, args := #["size-hint", how, file, toString offset, toString n],
        env := #[("DYLD_INSERT_LIBRARIES", some lib.toString),
          ("LEAN_POSIX_TEST_FSTAT_SIZE", size.map toString),
          ("LEAN_POSIX_TEST_PREAD_AT_MOST", most.map toString),
          ("LEAN_POSIX_TEST_PREAD_FAIL", fail)] }
    let name := if how == "at" then "readAt" else "readFileAt"
    t.check s!"{name} from {offset} of {n}, size {size}, preads of at most {most}, failing {fail}"
      (r.exitCode == 0 && r.stdout == out ++ "\n" && r.stderr == err)
      s!"{r.exitCode} {r.stdout.quote} {r.stderr.quote}"

/-- `appendLine`: a new file, a file whose last line is whole, one whose last line
is cut, one replaced by rename, a megabyte at once, and what it refuses. -/
def appends (t : T) (dir : System.FilePath) : IO Unit := do
  let log := dir / "append.log"
  let r ← appendLine log (bytes "")
  t.check "appendLine of nothing opens nothing" (r == .ok false && !(← log.pathExists)) s!"{repr r}"
  let r ← appendLine log (bytes "a\n")
  t.check "appendLine makes a missing file" (r == .ok false && (← IO.FS.readFile log) == "a\n") s!"{repr r}"
  let r ← appendLine log (bytes "b\n")
  t.check "after a whole line it adds no newline" (r == .ok false && (← IO.FS.readFile log) == "a\nb\n") s!"{repr r}"
  IO.FS.withFile log .append (·.putStr "cu")
  let r ← appendLine log (bytes "c\n")
  t.check "after a cut line it ends that line first"
    (r == .ok true && (← IO.FS.readFile log) == "a\nb\ncu\nc\n") s!"{repr r} {(← IO.FS.readFile log).quote}"
  let other := dir / "append.new"
  IO.FS.writeFile other "x"
  IO.FS.rename other log
  let r ← appendLine log (bytes "d\n")
  t.check "a file replaced by rename gets the line, after its own cut one"
    (r == .ok true && (← IO.FS.readFile log) == "x\nd\n") s!"{repr r}"
  let big := String.ofList (List.replicate 1000000 'y') ++ "\n"
  let r ← appendLine log big.toUTF8
  let got ← IO.FS.readFile log
  t.check "a megabyte goes in whole" (r == .ok false && got.length == 4 + big.length && got.endsWith big) s!"{repr r} {got.length}"
  let r ← appendLine dir (bytes "e\n")
  t.check "a directory is EISDIR" (r == .error 21) s!"{repr r}"
  let fifo := dir / "append.fifo"
  discard <| IO.Process.output { cmd := "/usr/bin/mkfifo", args := #[fifo.toString] }
  let r ← appendLine fifo (bytes "e\n")
  t.check "a fifo is EFTYPE, not a file to append to" (r == .error 79) s!"{repr r}"
  let r ← appendLine (dir / "none" / "log") (bytes "e\n")
  t.check "no directory is ENOENT" (r == .error 2) s!"{repr r}"

/-- What `fd` gives until it holds `n` lines or ends, in at most 100 reads. -/
def linesOf (fd : UInt32) (n : Nat) : IO String := do
  let mut acc := ByteArray.empty
  for _ in [0:100] do
    if (text acc).foldl (fun k c => if c == '\n' then k + 1 else k) 0 ≥ n then break
    let b ← read fd 256
    if b.size == 0 then break
    acc := acc ++ b
  return text acc

def pty (t : T) : IO Unit := do
  let r ← openPty
  t.check "openPty gives two descriptors" (match r with | .ok (m, s) => m < 0x80000000 && s < 0x80000000 | .error _ => false)
    s!"{repr r}"
  let (m, s) := r.toOption.getD (0xffffffff, 0xffffffff)
  t.check "the slave is a terminal" (← isatty s)
  -- The new slave's attributes as `stty(1)` says them. The speed and the
  -- characters are macOS's for a new terminal (`<sys/ttydefaults.h>`:
  -- TTYDEF_SPEED, CEOF, CINTR, CERASE); VMIN and VTIME are raw mode's.
  let (pr, pw) ← Posix.pipe
  let sttyPid ← spawn #["/bin/stty", "-a"] #[] s pw pw
  close pw
  let attrs ← linesOf pr 100
  let sttyStatus ← waitpid sttyPid
  close pr
  let settings := (attrs.splitToList (fun c => c == ';' || c == '\n' || c == '\t')).map (·.trimAscii.toString)
  let words := attrs.splitToList (·.isWhitespace)
  t.check "a new slave has the system's speed and end-of-file, interrupt and erase characters"
    (sttyStatus == 0 && ["speed 9600 baud", "eof = ^D", "intr = ^C", "erase = ^?", "min = 1", "time = 0"].all
      fun a => settings.any fun x => x == a || x.endsWith s!" {a}") attrs.quote
  t.check "and it receives, and is raw"
    (["cread", "cs8", "-icanon", "-isig", "-iexten", "-echo", "-opost", "-icrnl", "-inlcr", "-igncr", "-ixon"].all words.contains) attrs.quote
  -- A tty opened again through its descriptor, to write as a child would.
  let w ← IO.FS.Handle.mk s!"/dev/fd/{s}" .write
  w.putStr "a\nb\n"
  w.flush
  t.check "the pty is raw: \\n stays \\n on output" (text (← read m 64) == "a\nb\n")
  -- Input, which ends in \n so that a terminal in canonical mode gives it too.
  -- An echo is queued for the master before the slave has the input, so it would
  -- come before the "!" written after.
  discard <| writeAll m (bytes "q\r\n")
  let typed := text (← read s 64)
  discard <| writeAll s (bytes "!")
  let back := text (← read m 64)
  t.check "the pty is raw: input reaches the slave as typed, nothing echoed"
    (typed == "q\r\n" && back == "!") s!"{typed.quote} {back.quote}"
  let d ← t.fd "dupPrivate copies a pty's slave" (← dupPrivate s)
  let r ← dup2 m d
  t.check "dup2 onto an open descriptor succeeds" (r == .ok ()) s!"{repr r}"
  let w2 ← IO.FS.Handle.mk s!"/dev/fd/{d}" .write
  w2.putStr "z"
  w2.flush
  t.check "dup2 makes a copy: a write to the master's copy reaches the slave" (text (← read s 8) == "z")
  close d
  close s
  close m
  -- A child on a pty that its session controls: the size set before it starts, and
  -- again while it runs, which it hears as SIGWINCH (`tests winch`, which watches
  -- for it on a kqueue before it prints the first size, so none is missed).
  let (m, s) ← t.pty
  let r ← trySpawn #["true"] #[] s s s (ctty := true)
  let refused := match r with | .error f => f == { stage := "TIOCSCTTY", errno := 1 } | .ok _ => false
  t.check "ctty outside a session of its own fails at TIOCSCTTY with EPERM" refused s!"{repr r}"
  t.check "setWinSize sets a pty's size" ((← setWinSize s 33 77) == 0)
  let sz ← winSizeOf s
  let szm ← winSizeOf m
  t.check "winSizeOf a pty's slave and master gives the size set"
    (sz.toOption == some (33, 77) && szm.toOption == some (33, 77)) s!"{sz.toOption} {szm.toOption}"
  let rows ← setWinSize s 65536 80
  let cols ← setWinSize s 24 65536
  let kept := (← winSizeOf s).toOption
  t.check "setWinSize refuses a dimension above 65535 with EINVAL, the size left as it was"
    (rows == 22 && cols == 22 && kept == some (33, 77)) s!"{rows} {cols} {kept}"
  let most ← setWinSize s 65535 65535
  let got := (← winSizeOf s).toOption
  t.check "and sets 65535 by 65535" (most == 0 && got == some (65535, 65535)) s!"{most} {got}"
  discard <| setWinSize s 33 77
  let (pr, pw) ← Posix.pipe
  let np ← winSizeOf pr
  t.check "winSizeOf a pipe is ENOTTY" (match np with | .error e => e == 25 | .ok _ => false) s!"{np.toOption}"
  close pr; close pw
  let pid ← spawn #[(← IO.appPath).toString, "winch"] #[] s s s (setsid := true) (ctty := true)
  let first ← linesOf m 1
  t.check "with setsid and ctty, the pty is the child's controlling terminal, of the size set" (first == "33 77\n") first.quote
  t.check "setWinSize on the master" ((← setWinSize m 40 120) == 0)
  let second ← linesOf m 1
  t.check "a size set on the master reaches the child as SIGWINCH" (second == "40 120\n") second.quote
  -- A byte on the child's stdin, the slave: `kqWait` reports input, and nothing else.
  let w ← IO.FS.Handle.mk s!"/dev/fd/{m}" .write
  w.putStr "x"
  w.flush
  let third ← linesOf m 1
  t.check "a byte written to the master reaches the child's kqWait as input" (third == "input\n") third.quote
  t.check "and the child exits" ((← waitpid pid) == 0)
  close s
  close m
  -- With no descriptor left, in a child whose limit is 64: EMFILE at the master;
  -- with one left, EMFILE at the slave, the master closed again.
  let self := (← IO.appPath).toString
  let out ← IO.Process.output { cmd := "/bin/sh", args := #["-c", "ulimit -S -n 64 && exec \"$0\" open-pty-emfile", self] }
  t.check "openPty with no descriptor left fails with EMFILE, and with one left too, leaving it free"
    (out.exitCode == 0 && out.stdout == "24 24 freed\n") s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  -- Failures of the copies, in a child whose limit is 64.
  let out ← IO.Process.output { cmd := "/bin/sh", args := #["-c", "ulimit -S -n 64 && exec \"$0\" dup-limit", self] }
  t.check "dupPrivate and dup2 say EBADF for no descriptor and past the limit, dup2 leaving its target; with none left dupPrivate says EMFILE and dup2 still copies; one freed is dupPrivate's again"
    (out.exitCode == 0 && out.stdout == "closed 9 full 24 from 9 kept past 9 onto ok same ok none 9 again freed\n")
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  -- A spawn as soon as the copy exists, between any two calls that would make it.
  let probe := ((← IO.appPath).parent.getD ".") / "lean-posix-exec-signal.dylib"
  let out ← IO.Process.output
    { cmd := self, args := #["dup-spawn"],
      env := #[("DYLD_INSERT_LIBRARIES", some probe.toString), ("LEAN_POSIX_TEST_SPAWN_AT_COPY", some "200")] }
  t.check "a child started the moment dupPrivate's copy exists has the original and not the copy"
    (out.exitCode == 0 && out.stderr == "probe: original open, copy closed\n")
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  -- loginTty in a child, as it makes a new session.
  let out ← IO.Process.output { cmd := self, args := #["login-tty"] }
  t.check "loginTty fails with EBADF on no descriptor, ENOTTY on a pipe, and makes a pty the controlling terminal and stdio, closing the slave"
    (out.exitCode == 0 && out.stdout == "9 25 ok true true true x\n") s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

/-- A copy of this program in `dir`, run as `tests ctty-spawn`: what its `ctty`
spawn said. -/
def cttySpawnFrom (dir : System.FilePath) : IO String := do
  IO.FS.createDirAll dir
  let copy := dir / "tests"
  discard <| IO.Process.output { cmd := "/bin/cp", args := #[(← IO.appPath).toString, copy.toString] }
  return (← IO.Process.output { cmd := copy.toString, args := #["ctty-spawn"] }).stdout

/-- A `ctty` spawn goes through the helper `lean-posix-ctty` next to
`IO.appPath`, which Lake builds next to these tests: an exec that fails there
comes back with its errno, as without `ctty`. A copy of this program in a
directory without the helper, or with one that speaks no protocol, fails its
`ctty` spawn at `ctty helper`. -/
def cttyHelper (t : T) (dir : System.FilePath) : IO Unit := do
  let (m, s) ← t.pty
  let r ← trySpawn #[(dir / "missing").toString] #[] s s s (setsid := true) (ctty := true)
  let failed := match r with | .error f => f == { stage := "exec", errno := 2 } | .ok _ => false
  t.check "a ctty spawn whose exec fails says so, with its errno" failed s!"{repr r}"
  close s; close m
  let alone ← cttySpawnFrom (dir / "alone")
  t.check "without the helper next to the program, a ctty spawn fails at ctty helper with ENOENT"
    (alone == "ctty helper 2\n") alone.quote
  let foreign := dir / "foreign"
  IO.FS.createDirAll foreign
  IO.FS.writeFile (foreign / cttyHelperName) "#!/bin/sh\nexit 0\n"
  discard <| IO.Process.output { cmd := "chmod", args := #["+x", (foreign / cttyHelperName).toString] }
  let said ← cttySpawnFrom foreign
  t.check "with a helper that does not greet, it fails at ctty helper with EPROTONOSUPPORT"
    (said == "ctty helper 43\n") said.quote

/-- The descriptors below `limit` open in a child, `tests open-fds LIMIT` with a
pipe as its stdout, which it reports as 1. -/
def childFds (limit : Nat) : IO (List Nat) := do
  let (r, w) ← Posix.pipe
  let pid ← spawn #[(← IO.appPath).toString, "open-fds", toString limit] #[] inherit w inherit
  close w
  let out ← linesOf r 1
  close r
  discard <| waitpid pid
  return (out.trimAscii.toString.splitOn " ").filterMap String.toNat?

/-- What a child inherits of the descriptors made here: none, neither
`openPty`'s master nor its slave, a `dupPrivate` copy, a kqueue, a lock's
descriptor or a pipe. Descriptors this process got from whoever started it do not
count. A copy of the slave with close-on-exec cleared, as `dup2` makes, shows
that the child reports what it inherits. -/
def inherited (t : T) (dir : System.FilePath) : IO Unit := do
  let (m, s) ← t.pty
  let k ← newKq
  let (pr, pw) ← Posix.pipe
  let d ← t.fd "dupPrivate gives the copy dup2 takes" (← dupPrivate s)
  let r ← dup2 s d
  t.check "dup2 onto a private copy succeeds" (r == .ok ()) s!"{repr r}"
  let copy ← t.fd "dupPrivate gives a second copy" (← dupPrivate s)
  -- Onto itself, which leaves it close-on-exec: the child below must not have it.
  let r ← dup2 copy copy
  t.check "dup2 of a private copy onto itself succeeds" (r == .ok ()) s!"{repr r}"
  match ← lockFile (dir / "inherited") false with
  | .error e => t.check "lockFile takes a lock" false s!"{e}"; close d
  | .ok lk =>
    let ours := [m, s, copy, k, lk, pr, pw].map (·.toNat)
    -- A failed copy, which the check refuses, is no limit to look up to.
    let limit := ((d :: [m, s, copy, k, lk, pr, pw]).filter (· < 0x80000000)).foldl (fun a x => max a x.toNat) 0 + 1
    let after ← childFds limit
    -- The baseline: a child started once the inheritable copy is closed, which has
    -- what this process got from whoever started it, and any of ours that leaked.
    close d
    let without ← childFds limit
    t.check "a child inherits none of openPty's master and slave, a dupPrivate copy, a kqueue, a lock or a pipe, but a copy dup2 made"
      (after.contains d.toNat && !without.contains d.toNat && copy < 0x80000000
        && ours.all (!after.contains ·) && after.filter (· != d.toNat) == without)
      s!"with dup2's copy {after}, without {without}; master {m} slave {s} dup2's copy {d} dupPrivate's {copy} kqueue {k} lock {lk} pipe {pr} {pw}"
    unlock lk
  close s; close copy; close pr; close pw; close k; close m

/-- The descriptors below `limit` open in `tests open-fds LIMIT`, spawned with
`keep` and a pipe as its stdout. The program opens some of its own as it starts
(Lean's runtime), which a child spawned with `keep := some #[]` shows. -/
def keptFds (limit : Nat) (keep : Array UInt32) : IO (List Nat) := do
  let (r, w) ← Posix.pipe
  let pid ← spawn #[(← IO.appPath).toString, "open-fds", toString limit] #[] inherit w inherit (keep := some keep)
  close w
  let out ← linesOf r 1
  close r
  discard <| waitpid pid
  return (out.trimAscii.toString.splitOn " ").filterMap String.toNat?

/-- `keep`: a child gets its 0, 1 and 2 and the descriptors named, and no other,
an inheritable copy and the parent's own close-on-exec ones included; the
parent's stay close-on-exec. A kept lock is held by the child once the parent
has let go of its own, until the child exits. With `ctty`, the helper's
descriptors do not reach the child. -/
def kept (t : T) (dir : System.FilePath) : IO Unit := do
  let .ok lk ← lockFile (dir / "kept") false | t.check "lockFile takes the lock to keep" false
  let (pr, pw) ← Posix.pipe
  -- An inheritable copy, which `keep` leaves out though no close-on-exec is on it.
  let d ← t.fd "dupPrivate copies a pipe's end" (← dupPrivate pr)
  let r ← dup2 pr d
  t.check "dup2 onto a pipe end's copy succeeds" (r == .ok ()) s!"{repr r}"
  let limit := [lk, pr, pw, d].foldl (fun a x => max a x.toNat) 0 + 1
  let own ← keptFds limit #[]
  let got ← keptFds limit #[lk]
  let ours := [lk, pr, pw, d].map (·.toNat)
  t.check "keep: the child has the kept descriptor and its own, none of the parent's others, an inheritable copy included"
    (got.contains 1 && own.all (!ours.contains ·) && got == (lk.toNat :: own).mergeSort)
    s!"with it {got}, with none kept {own}; lock {lk} pipe {pr} {pw} copy {d}"
  close d
  let without ← childFds limit
  t.check "and the parent's kept descriptor is still close-on-exec" (!without.contains lk.toNat) s!"{without}"
  -- The lock, kept by a child that waits for its stdin's end: held while it lives.
  let (ir, iw) ← Posix.pipe
  let pid ← spawn #["/bin/sh", "-c", "read x"] #[] ir (keep := some #[lk])
  close ir
  unlock lk
  match ← lockFile (dir / "kept") false with
  | .error e => t.check "a kept lock is held by the child once the parent let go of it" (e == lockHeld) s!"errno {e}"
  | .ok fd => t.check "a kept lock is held by the child once the parent let go of it" false; unlock fd
  close iw
  discard <| waitpid pid
  match ← lockFile (dir / "kept") false with
  | .ok fd => t.check "and free once the child exited" true; unlock fd
  | .error e => t.check "and free once the child exited" false s!"errno {e}"
  -- With ctty, through the helper.
  let (m, s) ← t.pty
  let pid ← spawn #[(← IO.appPath).toString, "open-fds", toString limit] #[] s s s (setsid := true) (ctty := true)
    (keep := some #[pw])
  let line ← linesOf m 1
  discard <| waitpid pid
  close s; close m
  let got := (line.trimAscii.toString.splitOn " ").filterMap String.toNat?
  t.check "keep with ctty: the child has its 0, 1, 2, its own and the kept descriptor, none of the helper's"
    (got == ([0, 1, 2, pw.toNat] ++ own.filter (· > 2)).mergeSort) s!"{line.quote} kept {pw}, own {own}"
  -- What keep refuses.
  let r ← trySpawn #["true"] (keep := some #[999])
  t.check "a kept descriptor that is not open fails at dup2 with EBADF" (r == .error { stage := "dup2", errno := 9 }) s!"{repr r}"
  let refused ← (do discard <| trySpawn #["true"] (keep := some #[2]); pure false) <|> pure true
  t.check "a kept descriptor 0, 1 or 2 is refused before anything starts" refused
  close pr; close pw
  -- The caller's own 0, 1 or 2 closed and the number taken by a close-on-exec
  -- descriptor: with `keep`, an inherited stream so taken stays closed in the
  -- child, while one that is not close-on-exec and an explicit one are passed on.
  for (case, want, what) in
      [("inherit", 7, "inherited streams that are not close-on-exec are passed on"),
       ("kqueue", 6, "a kqueue at the caller's 0 is not passed on as stdin"),
       ("pipes", 0, "close-on-exec pipe ends at the caller's 0, 1 and 2 are not passed on"),
       ("explicit", 3, "explicit streams are given while the caller's 0, 1 and 2 are close-on-exec"),
       ("record", 6, "through the helper, a kqueue at the caller's 0 is not passed on as stdin")] do
    let out ← IO.Process.output
      { cmd := (← IO.appPath).toString, args := #["kept-std", case, (dir / s!"kept-std-{case}").toString] }
    t.check s!"keep: {what}" (out.exitCode == want) s!"exit {out.exitCode}, wanted {want}"

/-- The record a `record` spawn wrote to `path`. -/
def recordAt (path : System.FilePath) : IO (Option SpawnRecord) := do
  return SpawnRecord.parse (← IO.FS.readFile path)

/-- `record`: the child's identity and session are in the file before its
program runs, and the file's lock is free once the caller let go of its own
while the program still runs; with `ctty` too; a record that cannot be written
runs no program; an exec that fails after it leaves the line; what it refuses. -/
def records (t : T) (dir : System.FilePath) : IO Unit := do
  let path := dir / "record"
  let .ok fd ← lockFile path false | t.check "lockFile takes the record's lock" false
  let (ir, iw) ← Posix.pipe
  let pid ← spawn #["cat"] #[] ir devNull (setsid := true) (record := some fd)
  close ir
  let who ← processIdentity pid
  unlock fd
  match ← lockFile path false with
  | .error e => t.check "record: the lock is free once the caller let go, while the program runs" false s!"errno {e}"
  | .ok again =>
    t.check "record: the lock is free once the caller let go, while the program runs" true
    let line ← recordAt path
    t.check "the record is the child's identity and its session, the child its leader"
      (match who with
        | .ok w => w.pid == pid && line == some (.identity w pid) && line.bind (·.sessionLeader?) == some w
        | .error _ => false)
      s!"{repr line} pid {pid} identity {repr who}"
    unlock again
  close iw
  let end_ ← waitOutcome pid
  t.check "and the program ran" (end_ == .exited 0) s!"{repr end_}"
  -- Without setsid, the session is the caller's, which the child does not lead.
  let path := dir / "record-nosid"
  let .ok fd ← lockFile path false | t.check "lockFile takes the record's lock" false
  let pid ← spawn #["true"] (record := some fd)
  unlock fd
  let line ← recordAt path
  t.check "without setsid the record's session is not the child's own"
    (match line with
      | some r@(.identity p s) => p.pid == pid && s != pid && r.sessionLeader? == none
      | _ => false) s!"{repr line} pid {pid}"
  discard <| waitpid pid
  -- With ctty, through the same helper.
  let path := dir / "record-ctty"
  let .ok fd ← lockFile path false | t.check "lockFile takes the record's lock" false
  let (m, s) ← t.pty
  let r ← trySpawn #["true"] #[] s s s (setsid := true) (ctty := true) (record := some fd)
  close s; close m
  unlock fd
  match r with
  | .error f => t.check "a ctty spawn with record runs" false s!"{repr f}"
  | .ok pid =>
    let line ← recordAt path
    t.check "a ctty spawn with record: the child leads its session"
      ((line.bind (·.sessionLeader?)).map (·.pid) == some pid) s!"{repr line} pid {pid}"
    discard <| waitpid pid
  -- A descriptor the record cannot be written to: no program runs.
  IO.FS.writeFile (dir / "record-ro") ""
  let h ← IO.FS.Handle.mk (dir / "record-ro") .read
  let ran := dir / "record-ran"
  let r ← trySpawn #["/usr/bin/touch", ran.toString] (record := some (← handleFd h))
  t.check "a record that cannot be written fails the spawn at record, the program not run"
    (r == .error { stage := "record", errno := 9 } && !(← ran.pathExists)) s!"{repr r}"
  discard h.isTty
  -- An exec that fails after the record: the line of a process that ran nothing.
  let path := dir / "record-noexec"
  let .ok fd ← lockFile path false | t.check "lockFile takes the record's lock" false
  let r ← trySpawn #[(dir / "missing").toString] (record := some fd)
  unlock fd
  let line ← recordAt path
  let gone ← match line with
    | some (.identity p _) => pure (some (← processIdentity p.pid))
    | _ => pure none
  t.check "an exec that fails after the record fails at exec and leaves the line of a process gone"
    (r == .error { stage := "exec", errno := 2 } && gone == some (.error 3)) s!"{repr r} {repr line} {repr gone}"
  -- What record refuses.
  let r ← trySpawn #["true"] (record := some 999)
  t.check "a record descriptor that is not open fails at dup2 with EBADF" (r == .error { stage := "dup2", errno := 9 }) s!"{repr r}"
  let (pr, pw) ← Posix.pipe
  for (name, act) in [("0, 1 or 2", trySpawn #["true"] (record := some 1)),
      ("a stream's source", trySpawn #["true"] #[] inherit pw (record := some pw)),
      ("kept", trySpawn #["true"] (keep := some #[pw]) (record := some pw))] do
    let refused ← (do discard act; pure false) <|> pure true
    t.check s!"a record descriptor that is {name} is refused before anything starts" refused
  close pr; close pw
  -- With the caller's 0 closed, the child's 0 stays closed through the helper
  -- with `keep`: the result pipe takes no such number, and a close-on-exec
  -- descriptor there would not be passed on.
  let out ← IO.Process.output
    { cmd := (← IO.appPath).toString, args := #["record-closed-stdin", (dir / "record-closed").toString] }
  t.check "record with the caller's 0 closed and keep: the child's 0 stays closed"
    (out.exitCode == 0 && out.stdout == "0 closed\n") s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  -- With the caller's 0 and 1 closed, the result pipe's write end takes no
  -- number a stream of the child's is put on.
  let out ← IO.Process.output
    { cmd := (← IO.appPath).toString, args := #["record-closed-stdout", (dir / "record-closed-out").toString] }
  t.check "record with the caller's 0 and 1 closed and an explicit stdout: the spawn runs, the record written"
    (out.exitCode == 0) s!"{out.exitCode} {out.stderr.quote}"

/-- The record's lock keeps another opener out until the helper has written its
line: the caller (`tests spawn-orphan`) is killed while the inserted library
holds the helper before it publishes, so that the helper alone holds the lock
`lockFile` then finds held, the record empty; held again once it has written, the
line is there and the lock still held; let go on, the lock is had, the whole line
there, and the program runs. That the program does not hold the lock is
`records`'s to show. -/
def recordBarrier (t : T) (dir : System.FilePath) : IO Unit := do
  let self := (← IO.appPath).toString
  let lib := ((← IO.appPath).parent.getD ".") / "lean-posix-exec-signal.dylib"
  let path := dir / "record-barrier"
  let (ir, iw) ← Posix.pipe
  let (r, w) ← Posix.pipe
  let caller ← spawn #[self, "spawn-orphan", path.toString]
    #[s!"DYLD_INSERT_LIBRARIES={lib}", "LEAN_POSIX_TEST_HOLD_PUBLISH=1"] ir w
  close ir; close w
  let said ← linesOf r 1
  let helper : Option UInt32 := match said.trimAscii.toString.splitOn " " with
    | ["held", pid] => pid.toNat?.map Nat.toUInt32
    | _ => none
  let some helper := helper
    | do
      t.check "record barrier: the helper is held before it publishes" false said.quote
      close iw; close r
      discard <| waitOutcome caller
  -- Taken while the helper is held: the program it becomes keeps this identity.
  let who ← processIdentity helper
  let killed ← kill caller.toInt32 9
  let end_ ← waitOutcome caller
  t.check "record barrier: the caller is killed while the helper is held before it publishes"
    (killed == 0 && end_ == Posix.ExitOutcome.signaled 9) s!"{said.quote} kill {killed} {repr end_}"
  let early ← lockFile path false
  let empty ← IO.FS.readFile path
  t.check "record barrier: with the caller gone and the line not written, another opener finds the lock held"
    (early == .error lockHeld && empty == "") s!"{repr early} {empty.quote}"
  if let .ok fd := early then unlock fd
  let sent ← writeAll iw (bytes "g")
  let written ← linesOf r 1
  let held ← lockFile path false
  let line ← recordAt path
  t.check "record barrier: with the line written and the helper not gone on, another opener finds the lock held"
    (sent == 0 && written == s!"written {helper}\n" && held == .error lockHeld && line.isSome)
    s!"write {sent} {written.quote} {repr held} {repr line}"
  if let .ok fd := held then unlock fd
  let sent ← writeAll iw (bytes "g")
  close iw
  -- Waits for the helper to close its copy, the last one.
  match ← lockFile path true with
  | .error e => t.check "record barrier: the lock is had once the helper goes on" false s!"errno {e}"
  | .ok fd =>
    let line ← recordAt path
    t.check "record barrier: the lock is had once the helper goes on, and the whole line is there then"
      (sent == 0 && match who, line with
        | .ok who, some (.identity p _) => who.pid == helper && p == who
        | _, _ => false)
      s!"write {sent} {repr line} helper {helper} identity {repr who}"
    unlock fd
  let rest ← linesOf r 1
  t.check "record barrier: and the program ran" (rest == "ran\n") rest.quote
  close r

/-- Through the helper the spawn succeeds only on the kernel's word that the
program was executed: a helper that ends at its exec, killed or of itself, after
its greeting, fails the spawn, the record's line left; a program that has ended
before the caller looks still counts as run; a caller that cannot watch for the
exec, or a helper that cannot watch its caller or get a kqueue, fails the spawn
and runs nothing, as does a helper that has reported and exited before the caller
watches, with its report; a wait for the exec that fails ends the child and fails
the spawn, whether the program has run or the helper is still at its exec;
and a helper whose caller exits or executes before letting it go on runs the
program, though another process holds the pipe it waits on. -/
def execAcknowledged (t : T) (dir : System.FilePath) : IO Unit := do
  let self := (← IO.appPath).toString
  let lib := ((← IO.appPath).parent.getD ".") / "lean-posix-exec-signal.dylib"
  let inserted := s!"DYLD_INSERT_LIBRARIES={lib}"
  let ran := dir / "ack-ran"
  for how in ["kill", "exit"] do
    for ctty in [false, true] do
      let path := dir / s!"ack-{how}-{ctty}"
      let .ok fd ← lockFile path false | t.check "lockFile takes the record's lock" false
      let (m, s) ← t.pty
      let env := #[inserted, s!"LEAN_POSIX_TEST_DIE_AT_EXEC={how}"]
      let r ← if ctty then trySpawn #["/usr/bin/touch", ran.toString] env s s s (setsid := true) (ctty := true)
        else trySpawn #["/usr/bin/touch", ran.toString] env (record := some fd)
      close s; close m
      unlock fd
      let line ← if ctty then pure none else recordAt path
      if let .ok pid := r then discard <| waitOutcome pid
      let with_ := if ctty then "ctty" else "record"
      t.check s!"a helper that ends at its exec ({how}, {with_}) fails the spawn at the result pipe with EIO, the program not run"
        (r == .error { stage := "the result pipe", errno := 5 } && !(← ran.pathExists)
          && (ctty || line matches some (.identity ..))) s!"{repr r} {repr line}"
  for (name, value, says, runs, what) in
      [("LEAN_POSIX_TEST_EXIT_BEFORE_WAIT", "1", "ran 0\n", true,
          "a program that has ended before the caller looks for its exec spawns"),
       ("LEAN_POSIX_TEST_REFUSE_WATCH", "exec", "the result pipe 12\n", false,
          "a spawn whose exec cannot be watched for fails at the result pipe with the errno, the program not run"),
       ("LEAN_POSIX_TEST_REFUSE_WATCH", "caller", "the result pipe 12\n", false,
          "a helper that cannot watch its caller fails the spawn at the result pipe with the errno, the program not run")] do
    let ran := dir / s!"ack-ran-{value}"
    let out ← IO.Process.output
      { cmd := self, args := #["spawn-record", (dir / s!"ack-record-{value}").toString, ran.toString],
        env := #[("DYLD_INSERT_LIBRARIES", some lib.toString), (name, some value)] }
    t.check what (out.exitCode == 0 && out.stdout == says && (← ran.pathExists) == runs)
      s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  -- A failed wait, a watch too late and the helper's failed `kqueue`, each forced; stderr says it was.
  for (name, env, says, probe, runs, what) in
      [("wait-ended", [("LEAN_POSIX_TEST_REFUSE_WAIT", "ended")], "the result pipe 12\n",
          "probe: exec wait refused, child exited\n", true,
          "a wait for the exec that fails once the program has run fails the spawn at the result pipe with the errno"),
       ("wait-stopped", [("LEAN_POSIX_TEST_DIE_AT_EXEC", "stop"), ("LEAN_POSIX_TEST_REFUSE_WAIT", "stopped")],
          "the result pipe 12\n", "probe: exec wait refused, child stopped\n", false,
          "a wait for the exec that fails with the helper stopped at its exec ends the helper and fails the spawn at the result pipe with the errno, the program not run"),
       ("watch-late", [("LEAN_POSIX_TEST_REFUSE_FSYNC", "28"), ("LEAN_POSIX_TEST_EXIT_BEFORE_WATCH", "1")],
          "record 28\n", "probe: exec watch, ESRCH\n", false,
          "a helper that has reported and exited before the caller watches for its exec fails the spawn with its report, the program not run"),
       ("record-nothing", [("LEAN_POSIX_TEST_ZERO_WRITE", "1")], "record 5\n",
          "probe: record write of nothing\n", false,
          "a record write that takes nothing fails the spawn at record with EIO, the program not run"),
       ("helper-kqueue", [("LEAN_POSIX_TEST_REFUSE_KQUEUE", "24")], "the result pipe 24\n",
          "probe: helper kqueue refused\n", false,
          "a helper that gets no kqueue fails the spawn at the result pipe with the errno, the program not run")] do
    let ran := dir / s!"ack-ran-{name}"
    let out ← IO.Process.output
      { cmd := self, args := #["spawn-record", (dir / s!"ack-record-{name}").toString, ran.toString],
        env := (("DYLD_INSERT_LIBRARIES", lib.toString) :: env).toArray.map fun (k, v) => (k, some v) }
    t.check what (out.exitCode == 0 && out.stdout == says && out.stderr == probe && (← ran.pathExists) == runs)
      s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  -- The caller exits, or executes `cat`, with a process of its own holding the go pipe open.
  for (how, ended, what) in
      [("exit", Posix.ExitOutcome.signaled 9, "exited"), ("exec", .exited 0, "executed another program")] do
    let (ir, iw) ← Posix.pipe
    let (r, w) ← Posix.pipe
    let caller ← spawn #[self, "spawn-orphan", (dir / s!"ack-orphan-{how}").toString]
      #[inserted, s!"LEAN_POSIX_TEST_LOSE_CALLER={how}"] ir w
    close ir; close w
    let said := (← linesOf r 2).splitOn "\n"
    let holder := match said with
      | first :: _ => (first.splitOn " ").getLast?.bind String.toNat?
      | [] => none
    let alive ← match holder with
      | some h => pure (h > 0 && (← kill h.toUInt32.toInt32 9) == 0)
      | none => pure false
    close iw
    let end_ ← waitOutcome caller
    t.check s!"a helper whose caller {what} before letting it go on runs the program, the go pipe held elsewhere"
      (alive && said.drop 1 == ["ran", ""] && end_ == ended) s!"{said} alive {alive} {repr end_}"
    close r

/-- `tests spawn-held HOOK RECORD OTHER`, run with `Tests/exec_signal.c`'s
hooks inserted: a `record` spawn on a thread of its own, its helper held where
`HOOK` says, and meanwhile a pipe, a direct spawn and a second `record` spawn
on this thread; then the helper is let go on. A spawn that blocks the others ends
this process by its watchdog. -/
def spawnHeld (hook record other : String) : IO UInt32 := do
  watchdogSection "a pipe and spawns beside a held helper"
  startWatchdog 60 -- delay: test deadline: this child, whose calls wait for ever when the held spawn blocks them
  let (ir, iw) ← Posix.pipe
  let (r, w) ← Posix.pipe
  let .ok fd ← lockFile record false | return 2
  let held ← IO.asTask (prio := .dedicated)
    (trySpawn #["/bin/echo", "ran"] #[s!"{hook}=1"] ir w (record := some fd))
  let said ← linesOf r 1
  IO.println ((said.splitOn " ").headD "")
  let (a, b) ← Posix.pipe
  close a; close b
  let .ok direct ← trySpawn #["/usr/bin/true"] | return 3
  let .ok fd' ← lockFile other false | return 4
  let .ok helped ← trySpawn #["/usr/bin/true"] (record := some fd') | return 5
  IO.println s!"others {← waitpid direct} {← waitpid helped}"
  IO.println s!"returned {← IO.hasFinished held}"
  -- A hold at the publication is two: before the line is written and after.
  discard <| writeAll iw (bytes "g")
  if hook == "LEAN_POSIX_TEST_HOLD_PUBLISH" then
    discard <| linesOf r 1
    discard <| writeAll iw (bytes "g")
  let .ok pid ← IO.ofExcept held.get | return 6
  close ir; close iw; close w
  IO.print (← linesOf r 1)
  IO.println s!"held {← waitpid pid}"
  return 0

/-- `tests spawn-lock KIND RECORD`, run with `Tests/exec_signal.c`'s hooks
inserted, which hold a thread inside a `pipe` (`pipe`), a direct spawn at its
`posix_spawn` (`spawn`), or a `record` spawn at its first pipe (`helper`) or at
its kqueue (`kqueue`), while this thread spawns, or for `spawn` makes a pipe,
and say whether it waited for the lock. -/
def spawnLockHeld (kind record : String) : IO UInt32 := do
  watchdogSection "a spawn beside a pipe being made"
  startWatchdog 60 -- delay: test deadline: this child, which waits for ever when the hook sees neither event
  let (r, w) ← Posix.pipe
  unless (← dup2 w 201) == .ok () && (← dup2 w 200) == .ok () do return 2
  let make : IO Unit := do
    let (a, b) ← Posix.pipe
    close a; close b
  let run : IO Unit := do discard <| waitpid (← spawn #["/usr/bin/true"])
  let recorded : IO Unit := do
    let .ok fd ← lockFile record false | throw (.userError "the record was not locked")
    let .ok pid ← trySpawn #["/usr/bin/true"] (record := some fd) | throw (.userError "no record spawn")
    discard <| waitpid pid
  let held ← match kind with
    | "pipe" => pure make
    | "spawn" => pure run
    | "helper" | "kqueue" => pure recorded
    | _ => return 2
  let first ← IO.asTask (prio := .dedicated) held
  IO.print (← linesOf r 1)
  if kind == "spawn" then make else run
  IO.ofExcept first.get
  IO.println "done"
  return 0

/-- A spawn through the helper holds no lock while it waits for the helper: with
the helper held before its greeting, or as it publishes its record, a pipe and
other spawns complete. The lock still keeps a pipe being made and a
`posix_spawn` apart, each way round, and holds over a helper spawn's pipes and
its kqueue. -/
def spawnLocking (t : T) (dir : System.FilePath) : IO Unit := do
  let self := (← IO.appPath).toString
  let lib := ((← IO.appPath).parent.getD ".") / "lean-posix-exec-signal.dylib"
  let inserted := ("DYLD_INSERT_LIBRARIES", some lib.toString)
  for (hook, said, what) in
      [("LEAN_POSIX_TEST_HOLD_START", "started", "before its greeting"),
       ("LEAN_POSIX_TEST_HOLD_PUBLISH", "held", "as it publishes its record")] do
    let out ← IO.Process.output
      { cmd := self,
        args := #["spawn-held", hook, (dir / s!"held-{said}").toString, (dir / s!"held-other-{said}").toString],
        env := #[inserted] }
    t.check s!"with a spawn's helper held {what}, a pipe, a direct spawn and a record spawn complete, and then the held spawn"
      (out.exitCode == 0 && out.stdout == s!"{said}\nothers 0 0\nreturned false\nran\nheld 0\n")
      s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  for (kind, call, what) in
      [("pipe", "pipe", "a spawn waits while a pipe is being made"),
       ("spawn", "spawn", "a pipe waits while a posix_spawn runs"),
       ("helper", "pipe", "a spawn waits while a record spawn makes its pipes"),
       ("kqueue", "kqueue", "a spawn waits while a record spawn makes its kqueue")] do
    let out ← IO.Process.output
      { cmd := self, args := #["spawn-lock", kind, (dir / s!"lock-{kind}").toString],
        env := #[inserted, ("LEAN_POSIX_TEST_SPAWN_LOCK", some call)] }
    t.check what (out.exitCode == 0 && out.stdout == "held\ndone\n" && out.stderr == "probe: contended\n")
      s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

/-- The exit status of `tests lock-handed PATH FD` with `fd`, and `open` (a shell
redirection) before it: 0 once it took over the lock, else the errno or 255, or
1000 plus the signal that ended it. Started by `spawn` without `keep`, so the
child gets every descriptor this process has open without close-on-exec, as an
exec of this process would; a child of Lean's `IO.Process.spawn` inherits no
descriptor beyond 0, 1 and 2 on this toolchain (`Posix/Spawn.lean`'s module doc). -/
def handedIn (path : System.FilePath) (fd : UInt32) (open_ : String := "") : IO UInt32 := do
  let pid ← spawn #["/bin/sh", "-c", s!"exec \"$0\" lock-handed \"$1\" {fd} {open_}", (← IO.appPath).toString, path.toString]
  return match ← waitOutcome pid with
    | .exited code => code.toUInt32
    | .signaled sig => 1000 + sig.toUInt32

/-- `lockHanded`: a lock kept across exec, taken over by the next program. -/
def handed (t : T) (dir : System.FilePath) : IO Unit := do
  let path := dir / "handed"
  let .ok fd ← lockFile path false | t.check "lockFile takes the lock to hand" false
  -- A copy with close-on-exec cleared, as a program hands it to its next build.
  let d ← t.fd "dupPrivate copies the lock's descriptor" (← dupPrivate fd)
  let r ← dup2 fd d
  t.check "dup2 onto the lock's copy succeeds" (r == .ok ()) s!"{repr r}"
  unlock fd
  -- The child's exec keeps it, as an exec of this process would.
  let code ← handedIn path d
  t.check "a program this process executes takes over the lock it is handed" (code == 0) s!"{code}"
  match ← lockHanded path d with
  | .ok got => t.check "lockHanded takes over the lock the descriptor holds" (got == d)
  | .error e => t.check "lockHanded takes over the lock the descriptor holds" false s!"{e}"
  let code ← handedIn path d
  t.check "and no child inherits it after" (code == 9) s!"{code}"
  match ← lockFile path false with
  | .error e => t.check "the lock stays held" (e == lockHeld) s!"errno {e}"
  | .ok _ => t.check "the lock stays held" false "it was taken again"
  let code ← handedIn path 9 s!"9<\"$1\""
  t.check "a descriptor of the file not holding a held lock gets lockHeld" (code == lockHeld) s!"{code}"
  let .ok other ← lockFile (dir / "other") false | t.check "lockFile takes another lock" false
  match ← lockHanded path other with
  | .error e => t.check "a descriptor of another file is refused with lockElsewhere" (e == lockElsewhere) s!"{e}"
  | .ok _ => t.check "a descriptor of another file is refused with lockElsewhere" false
  unlock other
  match ← lockHanded path 999 with
  | .error e => t.check "a descriptor not open gets EBADF" (e == 9) s!"{e}"
  | .ok _ => t.check "a descriptor not open gets EBADF" false
  match ← lockHanded (dir / "none") d with
  | .error e => t.check "a path not there gets ENOENT" (e == 2) s!"{e}"
  | .ok _ => t.check "a path not there gets ENOENT" false
  unlock d
  match ← lockFile path false with
  | .ok fd => t.check "closing the descriptor taken over lets the lock go" true; unlock fd
  | .error e => t.check "closing the descriptor taken over lets the lock go" false s!"errno {e}"

/-- Takes SA_RESTART off the handler `sig` has, so a blocking call the signal
interrupts fails with EINTR: 0, or the errno. A test's own, as no binding installs
a handler that returns without SA_RESTART. -/
@[extern "lean_posix_test_no_restart"]
opaque noRestart (sig : UInt32) : IO UInt32

/-- `disposition`'s code: 0, 1 or 2, or 1000 plus the errno. -/
@[extern "lean_posix_test_disposition"]
opaque dispositionRaw (sig : UInt32) : IO UInt32

/-- What signal `sig` does in this process, as `sigaction` reads it: "dfl" for its
default (SIG_DFL), "ign" when ignored (SIG_IGN), "caught" for a handler, or
the errno. -/
def disposition (sig : UInt32) : IO String := do
  return match ← dispositionRaw sig with
    | 0 => "dfl" | 1 => "ign" | 2 => "caught" | e => s!"errno {e - 1000}"

/-- Sets signal `sig` to ignored (SIG_IGN) in this process: whether that
failed. -/
@[extern "lean_posix_test_ignore_signal"]
opaque ignoreSignal (sig : UInt32) : IO Bool

/-- Whether the calling thread blocks signal `sig`, as its mask says
(`pthread_sigmask` with no new set). -/
@[extern "lean_posix_test_blocked"]
opaque blocked (sig : UInt32) : IO Bool

/-- Adds signal `sig` to the calling thread's mask: whether that failed. -/
@[extern "lean_posix_test_block_signal"]
opaque blockSignal (sig : UInt32) : IO Bool

/-- Whether stdin is the controlling terminal: `tcgetpgrp` succeeds on it only. -/
@[extern c inline "({ extern int tcgetpgrp(int); (void)(#1); lean_io_result_mk_ok(lean_box(tcgetpgrp(0) >= 0)); })"]
opaque controlling (_ : Unit) : IO Bool

/-- The calling thread's `pthread_t`, for `signalThread`. -/
@[extern c inline "({ extern void* pthread_self(void); lean_io_result_mk_ok(lean_box_uint64((uint64_t)pthread_self())); })"]
opaque thisThread : IO UInt64

/-- `pthread_kill`: the signal `sig` to the thread `thread` of this process, which
a signal sent to the process need not reach (any thread that does not block it
may take it; Lean runs `main` on a thread of its own): 0, or the errno. A kqueue's
EVFILT_SIGNAL does not see it. -/
@[extern c inline "({ extern int pthread_kill(void*, int); lean_io_result_mk_ok(lean_box_uint32((unsigned)pthread_kill((void*)#1, (int)#2))); })"]
opaque signalThread (thread : UInt64) (sig : UInt32) : IO UInt32

/-- Whether the thread `thread` (a `pthread_t`) of this process has entered the
system call numbered `call` and waits there in a wait that is not
uninterruptible: 1 when it does, 0 when it does not, and the high bit set with
the Mach error when `thread_get_state` or `thread_info` fails. arm64 only:
elsewhere flavor 6 is another, smaller register set, the buffers start zeroed,
and the result is 0 for every `call` but 0.

Two reads of the kernel's thread, in this order. `thread_get_state(ARM_THREAD_STATE64
= 6, 68 words)` gives the user registers saved on entry to the kernel, whose `x16`
holds the number of the system call the thread made: 131 for `flock`
(`bsd/kern/syscalls.master` 209) and 363 for `kevent` (`SYS_kevent` of the SDK's
`sys/syscall.h`), whose `libsystem_kernel` stubs are `mov x16, #0x83` and
`mov x16, #0x16b`, each then `svc #0x80`, as lldb disassembles them; so the
thread has entered `call` (unless user code left that number in `x16`, a scratch
register, and then faulted into a wait), and a caller that knows the call cannot
have returned knows it is still inside. Then
`thread_info(THREAD_BASIC_INFO = 3)` gives its `run_state`, which XNU sets to
`TH_STATE_WAITING` (3) only for a thread that waits, is not running and is not in
an uninterruptible wait (`osfmk/kern/thread.c` 2047-2057). It does not tell an
abort-safe wait from a merely interruptible one, nor name the wait channel, which
XNU does not export (no `wmesg` in `bsd/kern/kern_sysctl.c` or
`bsd/kern/proc_info.c`). Reading another thread's state holds and stops it but
leaves its wait as it is (`osfmk/kern/thread_act.c` `thread_get_state_internal`;
`thread_stop` and `thread_unstop` only set and clear `TH_SUSP`). -/
@[extern c inline "({ extern unsigned pthread_mach_thread_np(void*); extern int thread_info(unsigned, int, int*, unsigned*); extern int thread_get_state(unsigned, int, unsigned*, unsigned*); unsigned th = pthread_mach_thread_np((void*)#1); int info[10] = {0}; unsigned n = 10; unsigned long long st[34] = {0}; unsigned m = 68; int kr = thread_get_state(th, 6, (unsigned*)st, &m); if (kr == 0) kr = thread_info(th, 3, info, &n); lean_io_result_mk_ok(lean_box_uint32(kr != 0 ? 0x80000000u | (unsigned)kr : (st[16] == (unsigned long long)#2 && info[6] == 3) ? 1u : 0u)); })"]
opaque inCall (thread : UInt64) (call : UInt32) : IO UInt32

/-- `inCall` of `flock`. -/
def inFlock (thread : UInt64) : IO UInt32 := inCall thread 131

/-- `inCall thread call`, read up to `n` times until it is not 0 (interval: none; each
read is the next pair of Mach calls, the kernel's thread state being the producer,
which sends no event): its last result. -/
def inCallWithin (thread : UInt64) (call : UInt32) (n : Nat) : IO UInt32 := do
  let mut r := 0
  for _ in [0:n] do
    r ← inCall thread call
    if r != 0 then return r
  return r

/-- `lockDir` waits past a signal whose handler lacks SA_RESTART. A holder (`tests
lock-dir-hold`) takes the directory's lock; a waiter (`tests lock-dir-signal`)
catches SIGUSR1 (30) without SA_RESTART, says "ready" and blocks in `lockDir`.

On "go" the waiter's helper thread waits until `inFlock` sees its main thread
waiting in `flock` (`flock` cannot return before the holder ends, which comes
later), then sends it the signal with `pthread_kill` and says "sent"; the holder
ends only then. When the main thread is not seen there within the bound, the
helper says so and the test fails; it never signals early. By XNU's published
source (xnu-12377.1.9, commit f6217f891ac0 of apple-oss-distributions/xnu; the
running kernel's own source, xnu-13432, is not published):

- `__pthread_kill` calls `psignal_uthread` (`bsd/kern/kern_sig.c` 1141), whose
  `psignal_internal` finds the signal caught (2212), goes to `runlocked` (2313,
  2347) and calls `thread_abort_safely` (2560) before it returns.
- For a thread in an abort-safe wait (`at_safe_point`), `thread_abort_safely`
  calls `clear_wait_internal(thread, THREAD_INTERRUPTED)`
  (`osfmk/kern/thread_act.c` 566-567), which takes the thread off its wait queue
  and sets its wait result through `thread_go` (`osfmk/kern/sched_prim.c`
  1655-1659), all before `pthread_kill` returns; the holder's end can no longer
  wake it. `lf_setlock`'s sleep for a lock held elsewhere is such a wait: an
  `msleep` with PCATCH, "lockf:np" (`bsd/kern/kern_lockf.c` 547, 774), which
  `_sleep` makes THREAD_ABORTSAFE (`bsd/kern/kern_synch.c` 182-183). `_sleep` turns
  THREAD_INTERRUPTED with a pending signal whose handler lacks SA_RESTART into
  EINTR (`kern_synch.c` 292-299), and `lf_setlock` returns it (`kern_lockf.c`
  814-823).
- Not proven: that the wait `inFlock` sees is that one. `flock` reaches
  `lf_setlock` through the file system's `VNOP_ADVLOCK` (here APFS, whose source is
  not published), and `inFlock` cannot tell an abort-safe wait from another
  interruptible one. In another such wait `thread_abort_safely` only marks the
  thread aborted (`thread_act.c` 566-569), so its next abort-safe wait returns
  interrupted at once (`sched_prim.c` 1059-1062, 1090-1097); but if the holder
  ended before that, `lf_setlock` could take the lock without sleeping and the
  unfixed `lockDir` would pass.

The unfixed `lockDir` failed this test with "gave up" in 5 runs of 5, the main
thread seen in `flock` each time. -/
def lockDirSignal (t : T) (dir : System.FilePath) : IO Unit := do
  let d := dir / "dirlock"
  IO.FS.createDir d
  let self := (← IO.appPath).toString
  let holder ← IO.Process.spawn { cmd := self, args := #["lock-dir-hold", d.toString], stdin := .piped, stdout := .piped }
  let held ← holder.stdout.getLine
  t.check "a holder takes the directory's lock" (held == "held\n") held.quote
  let waiter ← IO.Process.spawn { cmd := self, args := #["lock-dir-signal", d.toString], stdin := .piped, stdout := .piped }
  let ready ← waiter.stdout.getLine
  t.check "the waiter catches SIGUSR1 without SA_RESTART" (ready == "ready\n") ready.quote
  t.check "inFlock says 0 for the calling thread, which runs" ((← inFlock (← thisThread)) == 0)
  waiter.stdin.putStrLn "go"
  waiter.stdin.flush
  let sent ← waiter.stdout.getLine
  t.check "the waiter's main thread is seen asleep in flock, and SIGUSR1 reaches it"
    (sent == "sent 0\n") sent.quote
  holder.stdin.putStrLn "go"
  holder.stdin.flush
  t.check "the holder ends" ((← holder.wait) == 0)
  let got ← waiter.stdout.getLine
  t.check "lockDir waits past EINTR and takes the lock once the holder ends"
    (got == "locked\n") got.quote
  t.check "the waiter ends" ((← waiter.wait) == 0)

/-- A string with a NUL byte, refused by every binding that would give it to libc
(which would act on the part before the NUL, so each case makes that part name
something the binding could have acted on), and offsets no `off_t` holds. -/
def refusals (t : T) (dir : System.FilePath) : IO Unit := do
  let file := dir / "nul"
  IO.FS.writeFile file "0123456789"
  let cut := file.toString ++ "\x00tail"
  let made := dir / "nul.made"
  let madeCut := made.toString ++ "\x00tail"
  t.check "readAt of a path with a NUL byte is empty" ((← readAt cut 0 3).size == 0)
  let r ← readFileAt cut 0 3
  t.check "readFileAt of a path with a NUL byte is EINVAL"
    (match r with | .error e => e == 22 | .ok _ => false)
  let r ← appendLine madeCut (bytes "a\n")
  let r0 ← appendLine cut (bytes "")
  t.check "appendLine of a path with a NUL byte is EINVAL, of no bytes too, and makes no file"
    (r == .error 22 && r0 == .error 22 && !(← made.pathExists)) s!"{repr r} {repr r0}"
  let before := (← file.metadata).modified
  let e ← setTimes cut 1000
  t.check "setTimes of a path with a NUL byte is EINVAL, no time set"
    (e == 22 && (← file.metadata).modified == before) s!"{e}"
  let r ← lockFile madeCut false
  t.check "lockFile of a path with a NUL byte is EINVAL, and makes no file"
    (r == .error 22 && !(← made.pathExists)) s!"{repr r}"
  let fd ← t.fd "lockFile takes the lock to hand" (← lockFile file false)
  let r ← lockHanded cut fd
  t.check "lockHanded of a path with a NUL byte is EINVAL" (r == .error 22) s!"{repr r}"
  unlock fd
  let r ← lockDir (dir.toString ++ "\x00tail")
  t.check "lockDir of a path with a NUL byte is EINVAL" (r == .error 22) s!"{repr r}"
  let a ← link cut made.toString
  let b ← link file.toString madeCut
  t.check "link with a NUL byte in either path is EINVAL, and links nothing"
    (a == 22 && b == 22 && !(← made.pathExists)) s!"{a} {b}"
  let r ← openEvents cut
  t.check "openEvents of a path with a NUL byte is EINVAL" (r == .error 22) s!"{repr r}"
  let k ← newKq
  let free ← lowestFree
  let r ← watch k cut 0
  t.check "watch of a path with a NUL byte is EINVAL, nothing left open"
    (r == .error 22 && (← lowestFree) == free) s!"{repr r}"
  close k
  let touch := #["/usr/bin/touch", madeCut]
  let atExec : SpawnFailure := { stage := "exec", errno := 22 }
  let refused (r : Except SpawnFailure UInt32) (f : SpawnFailure) : Bool :=
    match r with | .error g => g == f | .ok _ => false
  let tries : List (String × SpawnFailure × IO (Except SpawnFailure UInt32)) :=
    [("an argument", atExec, trySpawn touch),
     ("the program", atExec, trySpawn #["/usr/bin/true\x00tail"]),
     ("an env value", atExec, trySpawn #["/usr/bin/true"] #["A=b\x00c"]),
     ("an env name to remove", atExec, trySpawn #["/usr/bin/true"] #["HOME\x00tail"]),
     ("cwd", { stage := "chdir", errno := 22 }, trySpawn #["/usr/bin/true"] (cwd := some ⟨dir.toString ++ "\x00tail"⟩)),
     ("an argument, through the helper", atExec, trySpawn touch (setsid := true) (ctty := true))]
  -- Every open number below 256: an ioctl on each, which opens nothing.
  let openFds : IO (List Nat) := (List.range 256).filterM fun fd => do
    return match ← winSizeOf fd.toUInt32 with | .error 9 => false | _ => true
  let before ← openFds
  for (what, f, spawned) in tries do
    let r ← spawned
    if let .ok pid := r then discard <| waitpid pid
    t.check s!"trySpawn with a NUL byte in {what} fails with EINVAL" (refused r f) s!"{repr r}"
  t.check "and none of them ran" (!(← made.pathExists))
  let after ← openFds
  t.check "nor left a descriptor open" (after == before) s!"{before} {after}"
  -- `exec` and `execResume` return only when they did not become the program,
  -- which is `false`: one that did ends this run as failed.
  exec #["/usr/bin/false", "a\x00b"] "tests: exec refused, as meant"
  t.check "exec with a NUL byte in an argument returns" true
  let e ← execResume "/usr/bin/false\x00tail"
  t.check "execResume of a path with a NUL byte is EINVAL" (e == 22) s!"{e}"
  -- Offsets no byte of a file is at: past the end, as the offset 100 is.
  for offset in [(0x7ffffffffffffffe : UInt64), 0x7fffffffffffffff, 0x8000000000000000, 0xffffffffffffffff] do
    let got ← readAt file.toString offset 3
    t.check s!"readAt from {offset} is empty" (got.size == 0) s!"{got.size}"
    let r ← readFileAt file offset 3
    t.check s!"readFileAt from {offset} gives the file and no bytes"
      (match r with | .ok f => f.size == 10 && f.bytes.size == 0 | .error _ => false) (sayErrno r)
    let r ← readFileAt dir offset 3
    t.check s!"readFileAt of a directory from {offset} is EISDIR" (sayErrno r == "21") (sayErrno r)

def locks (t : T) (dir : System.FilePath) : IO Unit := do
  let path := dir / "lock"
  match ← lockFile path false with
  | .error e => t.check "lockFile takes a free lock" false s!"errno {e}"
  | .ok fd =>
    t.check "lockFile takes a free lock" true
    match ← lockFile path false with
    | .error e => t.check "a held lock is refused with lockHeld" (e == lockHeld) s!"errno {e}"
    | .ok _ => t.check "a held lock is refused with lockHeld" false "it was taken twice"
    unlock fd
    match ← lockFile path false with
    | .ok fd => t.check "an unlocked lock is free again" true; unlock fd
    | .error e => t.check "an unlocked lock is free again" false s!"errno {e}"
  match ← lockFile (dir / "no" / "lock") true with
  | .error e => t.check "lockFile with no directory gives ENOENT" (e == 2) s!"errno {e}"
  | .ok _ => t.check "lockFile with no directory gives ENOENT" false
  handed t dir
  unlock (← t.fd "lockDir locks a directory" (← lockDir dir.toString))
  let r ← lockDir (dir / "none").toString
  t.check "lockDir of no directory fails with ENOENT" (r == .error 2) s!"{repr r}"
  IO.FS.writeFile (dir / "plain") ""
  let r ← lockDir (dir / "plain").toString
  t.check "lockDir of a file fails with ENOTDIR" (r == .error 20) s!"{repr r}"
  lockDirSignal t dir
  IO.FS.writeFile (dir / "a") "a"
  t.check "link links a free name" ((← link (dir / "a").toString (dir / "b").toString) == 0)
  t.check "link refuses a taken name with EEXIST" ((← link (dir / "a").toString (dir / "b").toString) == 17)

/-- `nextEvent` waits past a signal whose handler lacks SA_RESTART (`tests
next-event-signal DIR`, run with the hook that says a `kevent` failed with
EINTR). The program catches SIGUSR1 (30) without SA_RESTART and blocks in
`nextEvent` of a watch of `DIR` whose other events never come: its own exit, and
a pipe nothing writes to unless the helper fails. Its helper thread waits until `inCall` sees the main
thread waiting in `kevent`, sends it the signal with `pthread_kill`, and only
then writes in `DIR` (also when the thread was not seen or signalled, so that the
wait ends and the report fails the test; a write that fails writes to the pipe
instead, which ends the wait too). A thread not seen there within the bound
fails the test. By XNU's published source (the commit `lockDirSignal` cites):

- `pthread_kill` aborts an abort-safe wait before it returns (the chain
  `lockDirSignal` states).
- `kqueue_scan` waits THREAD_ABORTSAFE (`bsd/kern/kern_event.c` 8039), and a
  wait result of THREAD_INTERRUPTED is EINTR with no further look at the events
  (7967-7969, 8054-8055), so the later write cannot end that `kevent` with an
  event.
- So an interrupted wait is EINTR whatever the handler's flags, and `kevent`
  is not restarted (`kern_event.c` 7759-7761 turns an ERESTART into EINTR too):
  SA_RESTART would not hide a missing loop.

The hook's line shows that the `kevent` did fail with EINTR. As in
`lockDirSignal`, that the wait `inCall` sees is that one is not proven: other
waits on the way (`kqlock`) are taken to be uninterruptible.

With the loop of `c/kqueue.c`'s `next` removed, `nextEvent` gave EINTR (4) here
in 5 runs of 5, the main thread seen in `kevent` each time. -/
def nextEventSignal (t : T) (dir : System.FilePath) : IO Unit := do
  let d := dir / "signalled"
  IO.FS.createDir d
  let lib := ((← IO.appPath).parent.getD ".") / "lean-posix-exec-signal.dylib"
  let out ← IO.Process.output
    { cmd := (← IO.appPath).toString, args := #["next-event-signal", d.toString],
      env := #[("DYLD_INSERT_LIBRARIES", some lib.toString), ("LEAN_POSIX_TEST_SAY_EINTR", some "1")] }
  t.check "nextEvent waits past EINTR from a signal and gives the directory's write that comes after it"
    (out.exitCode == 0 && out.stdout == s!"seen 1 sent 0 {repr (Except.ok 3 : Except UInt32 UInt32)}\n"
      && out.stderr == "probe: kevent EINTR\n")
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

def kq (t : T) (dir : System.FilePath) : IO Unit := do
  -- A process and its output: `head` echoes the 3 bytes it is given, then exits.
  let child ← IO.Process.spawn { cmd := "head", args := #["-c", "3"], stdin := .piped, stdout := .piped }
  let out ← handleFd child.stdout
  -- Open still once `child`'s handle is dropped, which closes `out`.
  let kept ← t.fd "dupPrivate copies the child's output" (← dupPrivate out)
  let wakes := dir / "wakes"
  IO.FS.createDirAll wakes
  let d ← t.fd "openEvents opens a directory" (← openEvents wakes.toString)
  let r ← openEvents (dir / "none").toString
  t.check "openEvents of no path gives ENOENT" (r == .error 2) s!"{r}"
  let w ← watched child.pid out (some d)
  t.check "watchSession watches a live process" !w.exited
  let k := w.kq
  IO.FS.writeFile (wakes / "1") ""
  t.check "nextEvent: the directory was written to" ((← event k) == 3)
  let (stdin, child) ← child.takeStdin
  stdin.putStr "abc"
  stdin.flush
  -- The kernel orders the exit neither after the readable output nor after the
  -- output's end: it may come before either.
  let early ← eventsUntil k 0 8
  t.check "nextEvent: the output is readable" (early.getLast? == some 0) s!"{early}"
  t.check "drainNow takes what is there without waiting" (text (← drainNow out) == "abc")
  let late ← eventsUntil k 1 8
  let evs := early ++ late
  t.check "nextEvent: the output closed" (late.getLast? == some 1) s!"{evs}"
  unwatchRead k out
  let after ← if evs.contains 2 then pure [] else (·::[]) <$> event k
  t.check "nextEvent: the process exited, before or after its output closed"
    ((evs ++ after).contains 2) s!"{evs} then {after}"
  discard child.wait
  -- The exit first, made certain: this program holds the output's write end.
  let (inR, inW) ← Posix.pipe
  let (outR, outW) ← Posix.pipe
  let pid ← spawn #["cat"] (stdin := inR) (stdout := outW)
  close inR
  let w3 ← watched pid outR
  t.check "watchSession watches a live cat" !w3.exited
  let k3 := w3.kq
  close inW
  t.check "nextEvent: the exit comes while the output is still open" ((← event k3) == 2)
  close outW
  t.check "nextEvent: then the output closes" ((← event k3) == 1)
  discard (waitpid pid)
  close k3
  close outR
  let w2 ← watched child.pid kept
  t.check "watchSession of an exited process says it exited" w2.exited
  close k
  let r ← nextEvent k
  t.check "nextEvent of a closed kqueue gives EBADF, not the process's exit" (r == .error 9) s!"{repr r}"
  let r ← nextEvent d
  t.check "nextEvent of a descriptor that is no kqueue gives EBADF" (r == .error 9) s!"{repr r}"
  close w2.kq
  close kept
  close d
  -- What it cannot watch, refused with the errno, nothing left open and the
  -- descriptor's flags as they were.
  let (pr, pw) ← Posix.pipe
  let me ← IO.Process.getPID
  -- Not open, and the number a kqueue made first would take.
  let free ← lowestFree
  let badFd ← watchSession me free none
  let badDir ← watchSession me pr (some free)
  let noDir ← watchSession me pr (some 0xffffffff)
  t.check "watchSession of a descriptor or directory not open gives EBADF, the descriptor left blocking"
    (sayErrno badFd == "9" && sayErrno badDir == "9" && sayErrno noDir == "9" && (← nonblocking pr) == 0
      && (← lowestFree) == free)
    s!"{sayErrno badFd} {sayErrno badDir} {sayErrno noDir}"
  close pr; close pw
  let self := (← IO.appPath).toString
  let faults := ((← IO.appPath).parent.getD ".") / "lean-posix-exec-signal.dylib"
  for which in ["none", "read", "vnode", "proc"] do
    let out ← IO.Process.output
      { cmd := self, args := #["watch-refused", wakes.toString],
        -- "none" refuses nothing: the same child's success.
        env := #[("DYLD_INSERT_LIBRARIES", some faults.toString), ("LEAN_POSIX_TEST_REFUSE_WATCH", some which)] }
    let want := if which == "none" then "ok 1 true\n" else "12 0 true\n"
    let name := if which == "none" then "watchSession with no watch refused: non-blocking, the kqueue the caller's to close"
      else s!"watchSession with the {which} watch refused: its errno, the kqueue closed, the flags kept"
    t.check name
      (out.exitCode == 0 && out.stdout == want) s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  let out ← IO.Process.output { cmd := "/bin/sh", args := #["-c", "ulimit -S -n 64 && exec \"$0\" kq-emfile", self] }
  t.check "with no descriptor left, watchSession, kqOpen and a second watchExit of a pid give EMFILE, the first watch kept, watchExits fails each pid once with it and its wait gives it"
    (out.exitCode == 0 && out.stdout == "24 24 true ok 24 24 24 0 24 24 true\n") s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  for (mode, errno_) in [("kq-first", "9"), ("kq-takes-0", "22")] do
    let out ← IO.Process.output { cmd := self, args := #["kq-setup-closed", mode] }
    t.check s!"kqSetup with stdin closed ({mode}) gives {errno_} and still watches SIGWINCH and SIGCONT"
      (out.exitCode == 0 && out.stdout == s!"{errno_} true true\n") s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  -- Two changes fail, each with its own errno: stdin's, EBADF, then SIGWINCH's.
  let out ← IO.Process.output
    { cmd := self, args := #["kq-setup-closed", "kq-first"],
      env := #[("DYLD_INSERT_LIBRARIES", some faults.toString), ("LEAN_POSIX_TEST_REFUSE_WATCH", some "winch")] }
  t.check "kqSetup gives the first errno of two, and watches what comes after both"
    (out.exitCode == 0 && out.stdout == "9 false true\n") s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  let r ← kqSetup 0xffffffff
  t.check "kqSetup on no kqueue gives EBADF" (r == .error 9) s!"{repr r}"
  nextEventSignal t dir

/-- A `cat` that lives until it is killed: its stdin stays open. -/
def waiter : IO (UInt32 × IO.Process.Child { stdin := .piped, stdout := .null }) := do
  let child ← IO.Process.spawn { cmd := "cat", stdin := .piped, stdout := .null }
  return (child.pid, child)

/-- `watchExits`, and the number its kqueue took, which the watch does not give
out: the lowest free one before the call, as no other thread opens a descriptor
meanwhile. -/
def watchedExits (pids : Array UInt32) : IO (ExitWatch × UInt32) := do
  let k ← lowestFree
  let w ← watchExits pids
  return (w, k)

/-- `ExitWatch`'s ownership of its kqueue: closed once, by `wait`, `waitAny` or
`close`, never under a blocked wait, and nothing done to a number that is no longer
the watch's. -/
def exitOwnership (t : T) : IO Unit := do
  let end_ (pid : UInt32) : IO Unit := discard <| killNow pid.toInt32
  let (r, wr) ← Posix.pipe
  -- A second wait over a number that another descriptor took, nothing watched
  -- and then a process watched.
  let (w, n) ← watchedExits #[]
  let opened ← nonblocking n
  let first ← w.wait
  let closed ← nonblocking n
  let took ← dup2 r n
  let second ← w.wait
  let kept ← nonblocking n
  t.check "ExitWatch.wait closes the kqueue, and a second gives EBADF and leaves the number's new descriptor open (nothing watched)"
    (opened != 2 && first == 0 && closed == 2 && took == .ok () && second == 9 && kept == 0)
    s!"{opened} {first} {closed} {repr took} {second} {kept}"
  close n
  let (a, ca) ← waiter
  let (w, n) ← watchedExits #[a]
  let opened ← nonblocking n
  end_ a
  let first ← w.wait
  discard ca.wait
  let closed ← nonblocking n
  let took ← dup2 r n
  let second ← w.wait
  let kept ← nonblocking n
  t.check "ExitWatch.wait closes the kqueue, and a second gives EBADF and leaves the number's new descriptor open (a process watched)"
    (opened != 2 && first == 0 && closed == 2 && took == .ok () && second == 9 && kept == 0)
    s!"{opened} {first} {closed} {repr took} {second} {kept}"
  close n
  -- Another kqueue takes the number: a delete there would say ENOENT, and the
  -- pid would be dropped.
  let k ← newKq
  let high ← highCopy k
  close k
  let took ← dup2 high n
  let after ← w.forget a
  t.check "ExitWatch.forget after wait does nothing to a kqueue that took the number"
    (took == .ok () && after.watching == #[a]) s!"{repr took} {after.watching}"
  close high
  close n
  -- Code that was not given the number closed it, and another descriptor, no
  -- kqueue, took it.
  let (b, cb) ← waiter
  let (w, n) ← watchedExits #[b]
  close n
  let took ← dup2 r n
  let kept ← w.forget b
  let res ← w.wait
  let still ← nonblocking n
  t.check "ExitWatch.forget that cannot delete keeps the pid" (kept.watching == #[b]) s!"{kept.watching}"
  t.check "ExitWatch.wait on a number that is no kqueue gives EBADF and does not close it"
    (took == .ok () && res == 9 && still == 0) s!"{repr took} {res} {still}"
  close n
  -- A value from before a `forget` waits for what the watch still holds.
  let (c, cc) ← waiter
  let w ← watchExits #[b, c]
  let w1 ← w.forget b
  let w2 ← w.forget c
  t.check "ExitWatch.forget of a value from before another forget gives what the watch still holds"
    (w1.watching == #[c] && w2.watching.isEmpty) s!"{w1.watching} {w2.watching}"
  t.check "ExitWatch.wait of a value from before forget does not wait for the forgotten" ((← w.wait) == 0)
  -- An exit already read from the kqueue (by its number): `forget` removes its pid.
  let (w, n) ← watchedExits #[b, c]
  end_ c
  let read ← kqWait n false
  let w1 ← w.forget c
  end_ b
  let res ← w1.wait
  t.check "ExitWatch.forget removes a pid whose exit was read from the kqueue already"
    (read == .ok { exited := #[c] } && w1.watching == #[b] && res == 0) s!"{repr read} {w1.watching} {res}"
  discard cb.wait
  discard cc.wait
  -- Two waits at once, `wait`s and then `waitAny`s: one is refused while the
  -- processes live, so the other has the kqueue, and a `close` then leaves it open.
  for (name, any) in [("wait", false), ("waitAny", true)] do
    let (d, cd) ← waiter
    let (e, ce) ← waiter
    let (w, n) ← watchedExits (if any then #[d, e] else #[d])
    let await := if any then w.waitAny else w.wait
    let one ← IO.asTask await .dedicated
    let two ← IO.asTask await .dedicated
    let refused ← IO.ofExcept (← IO.waitAny [one, two])
    w.close
    let held ← nonblocking n
    let pending := !((← IO.hasFinished one) && (← IO.hasFinished two))
    end_ d
    let x ← IO.ofExcept one.get
    let y ← IO.ofExcept two.get
    let closed ← nonblocking n
    t.check s!"of two ExitWatch.{name}s one gives EBADF at once and the other waits for the exit"
      (refused == 9 && pending && ((x == 9 && y == 0) || (x == 0 && y == 9))) s!"{refused} {pending} {x} {y}"
    t.check s!"ExitWatch.close beside a {name} leaves the kqueue open, and the {name} closes it"
      (held != 2 && closed == 2) s!"{held} {closed}"
    end_ e
    discard cd.wait
    discard ce.wait
  -- `waitAny` returns once the first has exited, the other living.
  let (f, cf) ← waiter
  let (g, cg) ← waiter
  let (w, n) ← watchedExits #[f, g]
  let opened ← nonblocking n
  end_ f
  let first ← w.waitAny
  -- Read before the next watch, whose kqueue takes the number.
  let closed ← nonblocking n
  let seen ← watchExits #[f, g]
  let second ← w.wait
  let third ← w.waitAny
  -- `n` is `seen`'s kqueue by now.
  let kept ← nonblocking n
  t.check "ExitWatch.waitAny returns at the first exit, the other process living, and closes the kqueue"
    (opened != 2 && first == 0 && seen.gone == #[f] && seen.watching == #[g] && closed == 2 && second == 9
      && third == 9 && kept != 2)
    s!"{opened} {first} {seen.gone} {seen.watching} {closed} {second} {third} {kept}"
  seen.close
  let none_ ← (← watchExits #[g]).forget g
  t.check "ExitWatch.waitAny with nothing watched returns 0 while the forgotten process lives"
    ((← none_.waitAny) == 0)
  -- `close` gives the watch up: nothing later touches what takes the number.
  let (w, n) ← watchedExits #[g]
  let opened ← nonblocking n
  w.close
  let closed ← nonblocking n
  let took ← dup2 r n
  w.close
  let after ← w.forget g
  let waits := (← w.wait, ← w.waitAny)
  let kept ← nonblocking n
  t.check "ExitWatch.close closes the kqueue, then waits give EBADF, forget and close do nothing"
    (opened != 2 && closed == 2 && took == .ok () && after.watching == #[g] && waits == (9, 9) && kept == 0)
    s!"{opened} {closed} {repr took} {after.watching} {waits} {kept}"
  close n
  end_ g
  discard cf.wait
  discard cg.wait
  -- What `forget` gives shares what the watch owns.
  let w ← watchExits #[]
  let copy ← w.forget 1
  let first ← copy.wait
  let second ← w.wait
  t.check "ExitWatch.wait of a copy takes the watch from the value it was made of" (first == 0 && second == 9)
    s!"{first} {second}"
  -- A stand-in says what it is given and has no kqueue.
  let free ← lowestFree
  let s ← ExitWatch.standIn (watching := #[1]) (gone := #[2]) (failed := #[(3, 9)])
  let empty ← ExitWatch.standIn
  let after ← s.forget 1
  let before := (← s.wait, ← s.waitAny, ← empty.wait, ← empty.waitAny)
  s.close
  let again ← s.wait
  let now ← lowestFree
  t.check "ExitWatch.standIn keeps what it is given, waits give EBADF, and it touches no descriptor"
    (s.watching == #[1] && s.gone == #[2] && s.failed == #[(3, 9)] && after.watching == #[1]
      && before == (9, 9, 9, 9) && again == 9 && now == free)
    s!"{s.watching} {s.gone} {s.failed} {after.watching} {before} {again} {free} {now}"
  close r
  close wr

/-- `ExitWatch`'s hidden parts do not compile outside its module:
`Tests/MustFail/ExitWatchHidden.lean` must give an error on each line it marks
`-- fails: TEXT`, each holding TEXT, and no error on any other, its public parts
used there included. `lake test` built what it imports. -/
def hiddenParts (t : T) : IO Unit := do
  -- This executable is `<package>/.lake/build/bin/tests`.
  let some build := (← IO.appPath).parent.bind (·.parent) | throw (IO.userError "no build directory")
  let some root := build.parent.bind (·.parent) | throw (IO.userError "no package directory")
  let file := root / "Tests" / "MustFail" / "ExitWatchHidden.lean"
  let lines := (← IO.FS.readFile file).splitOn "\n"
  let marked := lines.zipIdx.filterMap fun (line, i) =>
    match line.splitOn " -- fails: " with
    | [_, text] => some (i + 1, text)
    | _ => none
  let out ← IO.Process.output
    { cmd := "lean", args := #[file.toString], cwd := some root,
      env := #[("LEAN_PATH", some (build / "lib" / "lean").toString)] }
  -- One diagnostic a header `FILE:LINE:COL: ...`, its message on it and after it.
  let found := (out.stdout.splitOn s!"{file}:").drop 1
  let lineOf (d : String) : Nat := ((d.splitOn ":").head!.toNat?).getD 0
  let missing := marked.filter fun (n, text) =>
    !found.any fun d => lineOf d == n && (d.splitOn ": error").length > 1 && (d.splitOn text).length > 1
  let unmarked := found.filter fun d => (d.splitOn ": error").length > 1 && !marked.any (·.1 == lineOf d)
  t.check "ExitWatch's descriptor, state and constructor do not compile outside its module"
    (marked.length == 8 && out.exitCode == 1 && missing.isEmpty && unmarked.isEmpty)
    s!"exit {out.exitCode}, {marked.length} marked, missing {missing}\n{out.stdout}{out.stderr}"

def exits (t : T) : IO Unit := do
  exitOwnership t
  let end_ (pid : UInt32) : IO Unit := discard <| killNow pid.toInt32
  -- Live processes, watched, then ended: the wait returns once both have exited.
  let (a, ca) ← waiter
  let (b, cb) ← waiter
  -- Ended and reaped before it is watched.
  let (c, cc) ← waiter
  end_ c
  discard cc.wait
  let w ← watchExits #[a, b, a, c]
  t.check "watchExits watches live processes, each once" (w.watching == #[a, b]) s!"{w.watching}"
  t.check "watchExits: a reaped process is gone" (w.gone == #[c]) s!"{w.gone}"
  t.check "watchExits: nothing failed" w.failed.isEmpty s!"{w.failed}"
  end_ a
  end_ b
  t.check "ExitWatch.wait returns 0 once every watched process exited" ((← w.wait) == 0)
  -- Both have exited and neither is reaped: a zombie is gone too.
  let w2 ← watchExits #[a, b]
  t.check "watchExits: an exited process not yet reaped is gone"
    (w2.gone == #[a, b] && w2.watching.isEmpty) s!"{w2.watching} {w2.gone} {w2.failed}"
  t.check "ExitWatch.wait with nothing watched returns 0" ((← w2.wait) == 0)
  discard ca.wait
  discard cb.wait
  -- A process forgotten is not waited for: the wait returns while it lives.
  let (d, cd) ← waiter
  let (e, ce) ← waiter
  let w3 ← (← watchExits #[d, e]).forget d
  t.check "ExitWatch.forget drops the pid" (w3.watching == #[e]) s!"{w3.watching}"
  end_ e
  t.check "ExitWatch.wait waits for the watched only" ((← w3.wait) == 0)
  let w4 ← watchExits #[d]
  t.check "the forgotten process still lives" (w4.watching == #[d]) s!"{w4.gone}"
  end_ d
  t.check "and its exit ends a wait of its own" ((← w4.wait) == 0)
  discard cd.wait
  discard ce.wait
  -- A watch on a closed kqueue fails with EBADF: one closed at a number no open
  -- takes again, which before the close said of the reaped `a` ESRCH.
  let k ← newKq
  let high ← highCopy k
  close k
  let before ← watchExit high a
  close high
  let after ← watchExit high a
  t.check "watchExit on a closed kqueue gives EBADF" (before == 3 && after == 9) s!"{before} {after}"

/-- The exit watches refuse the numbers that name no one process, and `awaitExits`
takes no more exits than it is asked for. -/
def exitWaits (t : T) : IO Unit := do
  let none_ : Array UInt32 := #[0, 0x80000000, 0xffffffff]
  let k ← newKq
  let direct ← none_.mapM (watchExit k)
  t.check "watchExit refuses pid 0 and above 2^31-1 with EINVAL" (direct == #[22, 22, 22]) s!"{direct}"
  close k
  let w ← watchExits none_
  t.check "watchExits fails pid 0 and above 2^31-1 with EINVAL, watching none"
    (w.failed == none_.map (·, 22) && w.watching.isEmpty && w.gone.isEmpty) s!"{w.watching} {w.gone} {w.failed}"
  w.close
  let (r, wr) ← Posix.pipe
  let free ← lowestFree
  let sessions ← none_.mapM fun pid => return sayErrno (← watchSession pid r none)
  t.check "watchSession refuses pid 0 and above 2^31-1 with EINVAL, nothing left open, the descriptor left blocking"
    (sessions == #["22", "22", "22"] && (← lowestFree) == free && (← nonblocking r) == 0) s!"{sessions}"
  close r
  close wr
  -- Two exits on the kqueue before the first wait: both children have ended, as
  -- `waitUnreaped` says, and XNU posts the exit before that. The poll shows what the
  -- wait for one left, and blocks for nothing.
  let mut leaves := false
  for again in [false, true] do
    let (r, wr) ← Posix.pipe
    let a ← spawn #["/bin/cat"] #[] r (keep := some #[])
    let b ← spawn #["/bin/cat"] #[] r (keep := some #[])
    close r
    let k ← newKq
    let watched := (← watchExit k a, ← watchExit k b)
    close wr
    let ended := (← waitUnreaped a, ← waitUnreaped b)
    let ready := watched == (0, 0) && ended == (.ok (), .ok ())
    -- No wait without both exits on the kqueue: it could block for ever.
    if !again then
      let first ← if ready then some <$> awaitExits k 1 else pure none
      let left ← kqWait k true
      let n := match left with | .ok e => e.exited.size | .error _ => 0
      leaves := first == some 0 && n == 1
      t.check "awaitExits of one of two exits leaves the other on the kqueue" leaves
        s!"{watched} {repr ended} {first} {repr left}"
    else if leaves then
      let waits ← if ready then do
          let one ← awaitExits k 1
          let two ← awaitExits k 1
          pure (some (one, two))
        else pure none
      let left ← kqWait k true
      t.check "and two awaitExits of one each take both" (waits == some (0, 0) && left == .ok {})
        s!"{watched} {repr ended} {waits} {repr left}"
    close k
    discard <| waitpid a
    discard <| waitpid b
  -- A second watch of a pid whose watch is on the kqueue: 0 while it lives, and
  -- once it has exited, reaped or not, ESRCH, its exit left to be read once.
  for reaped in [false, true] do
    let (r, wr) ← Posix.pipe
    let a ← spawn #["/bin/cat"] #[] r (keep := some #[])
    close r
    let k ← newKq
    let first ← watchExit k a
    let before ← lowestFree
    let live ← watchExit k a
    let between ← lowestFree
    close wr
    let ended ← waitUnreaped a
    if reaped then discard <| waitpid a
    let then_ ← lowestFree
    let again ← watchExit k a
    let after ← lowestFree
    let left ← kqWait k true
    let nothing ← kqWait k true
    let read ← watchExit k a
    let state := if reaped then "reaped" else "not yet reaped"
    t.check s!"watchExit again on a live process gives 0, and once it exited ({state}) ESRCH, its unread exit read once after"
      (first == 0 && live == 0 && before == between && ended == .ok () && again == 3 && then_ == after
        && left == .ok { exited := #[a] } && nothing == .ok {} && read == 3)
      s!"{first} {live} {before} {between} {repr ended} {again} {then_} {after} {repr left} {repr nothing} {read}"
    close k
    unless reaped do discard <| waitpid a

def kqView (t : T) (dir : System.FilePath) : IO Unit := do
  let k ← newKq
  let file := dir / "watched"
  IO.FS.writeFile file ""
  let other := dir / "other"
  IO.FS.writeFile other ""
  let fd ← t.fd "watch watches a file" (← watch k file.toString 0)
  let fd2 ← t.fd "watch watches a file with another tag" (← watch k other.toString 1)
  let r ← kqWait k true
  t.check "kqWait with poll and nothing new gives the empty record" (r == .ok {}) s!"{repr r}"
  -- A wait with a timeout and nothing to report gives the empty record once the time has passed.
  let t0 ← IO.monoMsNow
  let r ← kqWaitFor k 50
  let took := (← IO.monoMsNow) - t0
  t.check "kqWaitFor with nothing new gives the empty record" (r == .ok {}) s!"{repr r}"
  t.check "kqWaitFor waits its time out" (took >= 50) s!"{took} ms"
  -- An event that comes before the time is up is reported.
  IO.FS.withFile file .append (·.putStr "x")
  let t0 ← IO.monoMsNow
  let r ← kqWaitFor k 60000
  let took := (← IO.monoMsNow) - t0
  t.check "kqWaitFor reports an event that comes first, before its time is up"
    (r == .ok { changed := #[fd] } && took < 60000) s!"{repr r} after {took} ms"
  IO.FS.withFile file .append (·.putStr "x")
  IO.FS.withFile other .append (·.putStr "x")
  let r ← kqWait k true
  t.check "kqWait: a file of tag 0, by its descriptor, and one of another tag, and no process exited"
    (r == .ok { changed := #[fd], tagged := true }) s!"{repr r}"
  -- A process's exit, watched on the same kqueue: its pid, no descriptor.
  let (a, ca) ← waiter
  t.check "watchExit on kqWait's kqueue" ((← watchExit k a) == 0)
  discard <| killNow a.toInt32
  let r ← kqWait k false
  t.check "kqWait: a watched process exited" (r == .ok { exited := #[a] }) s!"{repr r}"
  discard ca.wait
  let r ← watch k (dir / "none").toString 0
  t.check "watch of no file gives ENOENT" (r == .error 2) s!"{r}"
  close fd
  close fd2
  close k
  -- A file that opens, on no kqueue (-1, which no descriptor reuses): the watch fails
  -- with kevent's errno, and the file's descriptor is closed.
  let r ← watch 0xffffffff file.toString 0
  t.check "watch on no kqueue gives EBADF" (r == .error 9) s!"{r}"
  -- A wait on no kqueue (-1) fails with EBADF, polling or not, timed or not.
  let r ← kqWait 0xffffffff true
  t.check "kqWait with poll on no kqueue gives EBADF" (r == .error 9) s!"{repr r}"
  let r ← kqWait 0xffffffff false
  t.check "kqWait on no kqueue gives EBADF" (r == .error 9) s!"{repr r}"
  let r ← kqWaitFor 0xffffffff 60000
  t.check "kqWaitFor on no kqueue gives EBADF" (r == .error 9) s!"{repr r}"

/-- Writes to the non-blocking `fd` until it takes nothing more: EAGAIN (35), or
the errno that ended it, or 0 when it still took bytes after 1000 writes. -/
def fill (fd : UInt32) : IO UInt32 := do
  let chunk := ByteArray.mk (Array.replicate 4096 120)
  for _ in [0:1000] do
    if let .error e ← writeOnce fd chunk then return e
  return 0

/-- `kqWait` for an event that the step before it made, or the empty record when it
does not come, so that the check of it fails and not the whole run. -/
def soon (k : UInt32) : IO (Except UInt32 KqEvents) :=
  kqWaitFor k 5000 -- delay: test deadline: reached only when the event does not come

/-- `watchRead` and `watchWrite`: descriptors of pipes and ptys on one kqueue, each
listed while it is ready and by its own watch only. -/
def fdWatches (t : T) (dir : System.FilePath) : IO Unit := do
  let k ← newKq
  let look := kqWait k true
  let (r1, w1) ← Posix.pipe
  let (r2, w2) ← Posix.pipe
  let made := [← watchRead k r1, ← watchRead k r2, ← watchRead k r1]
  let quiet ← look
  t.check "watchRead watches two pipes, one of them twice, and an empty pipe is not readable"
    (made == [.ok (), .ok (), .ok ()] && quiet == .ok {}) s!"{repr made} {repr quiet}"
  discard <| writeAll w2 (bytes "ab")
  let first ← soon k
  let again ← look
  t.check "kqWait lists the pipe written to as readable, alone and once, and again while it is unread"
    (first == .ok { readable := #[r2] } && again == first) s!"{r2}: {repr first} {repr again}"
  discard <| writeAll w1 (bytes "c")
  let both ← look
  t.check "two readable pipes are both listed"
    (both matches .ok { input := false, resized := false, continued := false, changed := #[], tagged := false,
                        exited := #[], readable := #[_, _], writable := #[] }
      && (both.toOption.map fun e => e.readable.contains r1 && e.readable.contains r2) == some true) s!"{repr both}"
  discard <| read r2 64
  let one ← look
  discard <| read r1 64
  let none_ ← look
  t.check "a pipe read empty is listed no more" (one == .ok { readable := #[r1] } && none_ == .ok {})
    s!"{r1}: {repr one} {repr none_}"
  close w2
  let ended ← soon k
  let still ← look
  unwatchRead k r2
  let off ← look
  t.check "a pipe whose writer is gone is readable, at each wait until unwatchRead"
    (ended == .ok { readable := #[r2] } && still == ended && off == .ok {}) s!"{r2}: {repr ended} {repr still} {repr off}"
  -- Closed with bytes in it, the file kept open by a copy: only the close ends the watch.
  discard <| writeAll w1 (bytes "d")
  let copy ← highCopy r1
  let before ← look
  close r1
  let after ← look
  t.check "closing a watched descriptor ends its watch, a copy of it still open"
    (before == .ok { readable := #[r1] } && after == .ok {} && copy != 0xffffffff) s!"{r1}: {repr before} {repr after} {copy}"
  close copy
  close w1
  close r2
  -- Room to write: a pipe filled, then emptied, then its reader gone.
  let (r, w) ← Posix.pipe
  let nb ← setNonblocking w true
  let made ← watchWrite k w
  let room ← soon k
  -- A blocking pipe would never be done with the filling.
  let full ← if nb == .ok () then fill w else pure 0
  let none_ ← look
  t.check "watchWrite: an empty pipe is writable, and a full one is not"
    (nb == .ok () && made == .ok () && room == .ok { writable := #[w] } && full == 35 && none_ == .ok {})
    s!"{w}: {repr nb} {repr made} {repr room} {full} {repr none_}"
  let _ ← drainNow r
  let room ← soon k
  unwatchWrite k w
  let off ← look
  t.check "a full pipe that is emptied is writable again, until unwatchWrite"
    (room == .ok { writable := #[w] } && off == .ok {}) s!"{w}: {repr room} {repr off}"
  if nb == .ok () then discard <| fill w
  let made ← watchWrite k w
  let none_ ← look
  close r
  let gone ← soon k
  let e ← writeOnce w (bytes "x")
  t.check "a full pipe whose reader closes is writable, and the write gives EPIPE"
    (made == .ok () && none_ == .ok {} && gone == .ok { writable := #[w] } && e == .error 32)
    s!"{w}: {repr made} {repr none_} {repr gone} {repr e}"
  close w
  -- One descriptor, a pty's master, with both watches; each ends alone.
  let (m, s) ← t.pty
  let (m2, s2) ← t.pty
  let made := [← watchRead k m, ← watchWrite k m, ← watchRead k m2]
  discard <| writeAll s (bytes "o")
  let both ← soon k
  unwatchWrite k m
  let reads ← look
  let again ← watchWrite k m
  unwatchRead k m
  let writes ← look
  t.check "a pty's master is listed as readable and as writable, and either watch ends without the other"
    (made == [.ok (), .ok (), .ok ()] && both == .ok { readable := #[m], writable := #[m] }
      && reads == .ok { readable := #[m] } && again == .ok () && writes == .ok { writable := #[m] })
    s!"{m}: {repr made} {repr both} {repr reads} {repr again} {repr writes}"
  unwatchWrite k m
  discard <| writeAll s2 (bytes "p")
  let second ← soon k
  t.check "and a second pty's master on the same kqueue is listed by its own number"
    (second == .ok { readable := #[m2] }) s!"{m2}: {repr second}"
  discard <| read m2 64
  close s2
  let ended ← soon k
  t.check "a pty's master is readable once its slave is closed" (ended == .ok { readable := #[m2] }) s!"{m2}: {repr ended}"
  close m2
  -- The slave, as a user's terminal is: both watches, and beside a file's and an exit's.
  let made := [← watchRead k s, ← watchWrite k s]
  discard <| writeAll m (bytes "k")
  let file := dir / "fd-watches"
  IO.FS.writeFile file ""
  let f ← t.fd "watch beside watchRead" (← watch k file.toString 0)
  IO.FS.withFile file .append (·.putStr "x")
  let all ← soon k
  t.check "a pty's slave is listed as readable and writable, beside a changed file"
    (made == [.ok (), .ok ()] && all == .ok { changed := #[f], readable := #[s], writable := #[s] })
    s!"{s} {f}: {repr made} {repr all}"
  close f
  close s
  close m
  -- Failures; the number is no descriptor, then the kqueue is none.
  let left := [← watchRead k 0xffffffff, ← watchWrite k 0xffffffff]
  let (r, w) ← Posix.pipe
  let noKq := [← watchRead 0xffffffff r, ← watchWrite 0xffffffff w]
  unwatchRead k r
  unwatchWrite k w
  let quiet ← look
  t.check "watchRead and watchWrite give EBADF for no descriptor and on no kqueue, and unwatching what is not watched does nothing"
    (left == [.error 9, .error 9] && noKq == [.error 9, .error 9] && quiet == .ok {})
    s!"{repr left} {repr noKq} {repr quiet}"
  close r
  close w
  let f ← t.fd "a regular file opens" (← openNonblocking file.toString)
  let null ← t.fd "/dev/null opens" (← openNonblocking "/dev/null")
  let made := [← watchRead k f, ← watchRead k null]
  let start ← soon k
  let still ← look
  let got := text (← read f 64)
  let atEnd ← look
  t.check "a regular file is readable, at each wait, before its end and not at it, and /dev/null cannot be watched"
    (made == [.ok (), .error 22] && start == .ok { readable := #[f] } && still == start && got == "x" && atEnd == .ok {})
    s!"{f}: {repr made} {repr start} {repr still} {got.quote} {repr atEnd}"
  IO.FS.writeFile file ""
  let cut ← soon k
  let rest ← readOnce f 64
  t.check "a regular file truncated below the offset is readable, with nothing to read"
    (cut == .ok { readable := #[f] } && (rest.toOption.map (·.size)) == some 0) s!"{f}: {repr cut} {sayErrno rest}"
  close f
  close null
  -- More ready descriptors than one wait gives: the next has the rest (observed on
  -- macOS 27.2, whose kqueue puts what it gave behind what it did not).
  let pipes ← (Array.range 70).mapM fun _ => Posix.pipe
  for (r, w) in pipes do
    discard <| watchRead k r
    discard <| writeAll w (bytes "x")
  let listed (e : Except UInt32 KqEvents) : Array UInt32 := (e.toOption.map (·.readable)).getD #[]
  let one := listed (← look)
  let two := listed (← look)
  t.check "of 70 readable pipes a wait lists 64, and it and the next list them all"
    (one.size == 64 && (pipes.filter fun (r, _) => one.contains r).size == 64
      && pipes.all fun (r, _) => one.contains r || two.contains r) s!"{one} {two}"
  for (r, w) in pipes do
    close r
    close w
  close k
  let out ← IO.Process.output { cmd := (← IO.appPath).toString, args := #["watch-stdin"] }
  t.check "descriptor 0 watched by watchRead is input, and by watchWrite is writable"
    (out.exitCode == 0 && out.stdout == "true true true true\n") s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

/-- `tests watch-stdin`: descriptor 0, made a pty's slave, under `watchRead` alone,
`watchRead` after `kqSetup`, both watches, then `watchWrite` alone. -/
def watchStdin : IO UInt32 := do
  let .ok (m, s) ← openPty | return 2
  let .ok () ← dup2 s 0 | return 3
  let k ← newKq
  let .ok () ← watchRead k 0 | return 4
  discard <| writeAll m (bytes "x")
  let alone ← soon k
  unwatchRead k 0
  setupKq k
  let .ok () ← watchRead k 0 | return 6
  let reads ← soon k
  let .ok () ← watchWrite k 0 | return 5
  let both ← soon k
  unwatchRead k 0
  let writes ← soon k
  IO.println s!"{alone == .ok { input := true }} {reads == .ok { input := true }} {both == .ok { input := true, writable := #[0] }} {writes == .ok { writable := #[0] }}"
  return 0

def starts (t : T) : IO Unit := do
  let me ← IO.Process.getPID
  let mine ← processStart me
  t.check "processStart of this process" (mine matches .ok _) s!"{repr mine}"
  let (a, ca) ← waiter
  let first ← processStart a
  let again ← processStart a
  t.check "processStart of a live child, the same each time"
    (first matches .ok _ && first.toOption == again.toOption) s!"{repr first} {repr again}"
  t.check "a child started after this process" (match mine, first with
    | .ok m, .ok f => m ≤ f
    | _, _ => false) s!"{repr mine} {repr first}"
  discard <| killNow a.toInt32
  -- Its exit, not reaped: a zombie, which has no start any more.
  let w ← watchExits #[a]
  discard w.wait
  let zombie ← processStart a
  t.check "processStart of an exited process not yet reaped is ESRCH" (zombie matches .error 3)
    s!"{repr zombie}"
  discard ca.wait
  let reaped ← processStart a
  t.check "processStart of a reaped process is ESRCH" (reaped matches .error 3) s!"{repr reaped}"
  let faults := ((← IO.appPath).parent.getD ".") / "lean-posix-exec-signal.dylib"
  let out ← IO.Process.output
    { cmd := (← IO.appPath).toString, args := #["short-pidinfo"],
      env := #[("DYLD_INSERT_LIBRARIES", some faults.toString), ("LEAN_POSIX_TEST_SHORT_PIDINFO", some "1")] }
  t.check "a short proc_pidinfo that sets no errno is EIO, not an errno left from before"
    (out.exitCode == 0 && out.stdout == "true 5\n") s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

/-- The errno of an `Except`, or none for a success. -/
def errnoOf : Except UInt32 α → Option UInt32
  | .ok _ => none
  | .error e => some e

/-- The token of `pid`; on an errno the check `name` fails with it and none comes back. -/
def T.token (t : T) (name : String) (pid : UInt32) : IO (Option AuditToken) := do
  match ← processAuditToken pid with
  | .ok k => t.check name true; return some k
  | .error e => t.check name false s!"errno {e}"; return none

/-- `line` written to `w` and read back from `r`: a `cat` between them runs. -/
def echoed (w r : UInt32) (line : String) : IO Bool := do
  discard <| writeAll w (bytes line)
  return (← linesOf r 1) == line

/-- Takes the token of `pid` over and over until `r` holds a byte, which `tests
exec-loop` writes when its last exec is done, living on until its stdin ends: how
many were taken, how many lookups said EAGAIN (they met an exec; the next one is
made at once), and the first other errno, which ends it, as the ESRCH of a child
that died does. -/
partial def tokensWhileExec (pid r : UInt32) (taken again : Nat) : IO (Nat × Nat × Option UInt32) := do
  if (← drainNow r).size > 0 then return (taken, again, none)
  match ← processAuditToken pid with
  | .ok _ => tokensWhileExec pid r (taken + 1) again
  | .error 35 => tokensWhileExec pid r taken (again + 1)
  | .error e => return (taken, again, some e)

/-- Audit tokens: a signal by token reaches the program it was taken from, and
gives ESRCH once that program has exec'd, exited or been reaped; the lookup's
errnos; a token taken at a spawn's return, through the helper too; tokens taken
while a child execs again and again. SIGWINCH (28), which a program ignores
unless it catches it, tries a token without harm; each step waits for what a
child says on a pipe or for its exit. -/
def auditTokens (t : T) : IO Unit := do
  let sent (r : Except UInt32 Unit) : Bool := r matches .ok _
  match ← selfAuditToken with
  | .error e => t.check "selfAuditToken" false s!"errno {e}"
  | .ok me =>
    let r ← signalAuditToken me 28
    t.check "a signal by this process's own token is sent" (sent r) s!"{repr (errnoOf r)}"
  -- A live child: refusals of signals, then its end by token, as a zombie and reaped.
  let (ir, iw) ← Posix.pipe
  let (or_, ow) ← Posix.pipe
  let pid ← spawn #["cat"] #[] ir ow
  close ir; close ow
  if let some k ← t.token "processAuditToken of a live child" pid then
    let r ← signalAuditToken k 28
    t.check "a signal by a live child's token is sent" (sent r) s!"{repr (errnoOf r)}"
    for sig in [(0 : UInt32), 32, 0x80000009] do
      let r ← signalAuditToken k sig
      t.check s!"signal {sig} by token is EINVAL" (errnoOf r == some 22) s!"{repr (errnoOf r)}"
    t.check "and the child runs on" (← echoed iw or_ "on\n")
    let r ← signalAuditToken k 9
    t.check "SIGKILL by token is sent" (sent r) s!"{repr (errnoOf r)}"
    -- The end of its input ends a child the signal missed.
    close iw
    discard <| (← watchExits #[pid]).wait
    let r ← signalAuditToken k 9
    t.check "the token of an exited child not yet reaped is ESRCH" (errnoOf r == some 3) s!"{repr (errnoOf r)}"
    let z ← processAuditToken pid
    t.check "processAuditToken of an exited child not yet reaped is ESRCH" (errnoOf z == some 3) s!"{repr (errnoOf z)}"
    let end_ ← waitOutcome pid
    t.check "the child died of the signal sent by token" (end_ == .signaled 9) s!"{repr end_}"
    let r ← signalAuditToken k 9
    t.check "the token of a reaped child is ESRCH" (errnoOf r == some 3) s!"{repr (errnoOf r)}"
  else
    close iw
    discard <| waitpid pid
  close or_
  let r ← processAuditToken 0
  let big ← processAuditToken 0x80000000
  t.check "processAuditToken of pid 0 or above 2^31-1 is EINVAL" (errnoOf r == some 22 && errnoOf big == some 22)
  if (← kill 1 0) == 1 then
    let r ← processAuditToken 1
    t.check "processAuditToken of launchd, root's, is EPERM" (errnoOf r == some 1) s!"{repr (errnoOf r)}"
  else t.check "skipped: this process may signal launchd" true
  -- Across an exec: the shell says it runs (macOS's `/bin/sh` execs the shell it
  -- stands for first), is told to exec `cat`, and `cat` echoes.
  let (ir, iw) ← Posix.pipe
  let (or_, ow) ← Posix.pipe
  let pid ← spawn #["/bin/sh", "-c", "echo ready; read go; exec /bin/cat"] #[] ir ow
  close ir; close ow
  t.check "the shell is ready" ((← linesOf or_ 1) == "ready\n")
  if let some old ← t.token "processAuditToken before an exec" pid then
    let r ← signalAuditToken old 28
    t.check "the token works before the exec" (sent r) s!"{repr (errnoOf r)}"
    discard <| writeAll iw (bytes "go\n")
    t.check "the child exec'd cat" (← echoed iw or_ "one\n")
    let r ← signalAuditToken old 9
    t.check "the token taken before the exec is ESRCH" (errnoOf r == some 3) s!"{repr (errnoOf r)}"
    t.check "and the process lives on" (← echoed iw or_ "two\n")
    if let some new ← t.token "processAuditToken after the exec" pid then
      let r ← signalAuditToken new 9
      t.check "the token taken after the exec ends it" (sent r) s!"{repr (errnoOf r)}"
  close iw; close or_
  let end_ ← waitOutcome pid
  t.check "that child died of SIGKILL" (end_ == .signaled 9) s!"{repr end_}"
  -- Through the helper, which execs the program before `trySpawn` returns.
  let dir ← IO.FS.createTempDir
  let mut bad : Array String := #[]
  for i in [0:50] do
    let .ok fd ← lockFile (dir / s!"record-{i}") false | bad := bad.push "lock"
    let (ir, iw) ← Posix.pipe
    let (or_, ow) ← Posix.pipe
    let pid ← spawn #["cat"] #[] ir ow (record := some fd)
    close ir; close ow; unlock fd
    let k ← processAuditToken pid
    unless ← echoed iw or_ "x\n" do bad := bad.push s!"{i}: no echo"
    match k with
    | .error e => bad := bad.push s!"{i}: take errno {e}"
    | .ok k =>
      if let .error e ← signalAuditToken k 9 then bad := bad.push s!"{i}: signal errno {e}"
    close iw; close or_
    let end_ ← waitOutcome pid
    unless end_ == .signaled 9 do bad := bad.push s!"{i}: ended {repr end_}"
  IO.FS.removeDirAll dir
  t.check "a token taken as a record spawn returns names the program, 50 times" bad.isEmpty s!"{bad}"
  -- While a child execs 200 times: every lookup gives a token, or EAGAIN.
  let (ir, iw) ← Posix.pipe
  let (r, w) ← Posix.pipe
  let pid ← spawn #[(← IO.appPath).toString, "exec-loop-start", "200"] #[] ir w
  close ir; close w
  t.check "the exec loop is ready" ((← linesOf r 1) == "ready\n")
  discard <| writeAll iw (bytes "go\n")
  let (taken, again, failed) ← tokensWhileExec pid r 0 0
  t.check "processAuditToken of a child that execs again and again gives a token or EAGAIN"
    failed.isNone s!"{taken} taken, {again} EAGAIN, then errno {repr failed}"
  if failed.isNone then
    if let some k ← t.token "processAuditToken of that child after its last exec" pid then
      let r ← signalAuditToken k 28
      t.check "and that token's signal is sent" (sent r) s!"{repr (errnoOf r)}"
  close iw
  let end_ ← waitOutcome pid
  t.check "the exec loop ran to its end" (end_ == .exited 0) s!"{repr end_}"
  close r

/-- Whether `wait` throws EINVAL. -/
def throwsEINVAL (wait : IO α) : IO Bool := do
  try
    discard wait
    return false
  catch
    | .invalidArgument _ 22 _ => return true
    | _ => return false

/-- What `exec` refuses without an `execvp`: an empty `argv`, and an array for
which no memory is given (`Tests/exec_signal.c` fails the allocation). Each in a
child, which says "returned" when `exec` does. -/
def execRefusals (t : T) : IO Unit := do
  let app := (← IO.appPath).toString
  let out ← IO.Process.output { cmd := app, args := #["exec-empty"] }
  t.check "exec of an empty argv says EINVAL after what, and returns"
    (out.exitCode == 0 && out.stdout == "returned\n" && out.stderr == "x: Invalid argument\n")
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  let faults := ((← IO.appPath).parent.getD ".") / "lean-posix-exec-signal.dylib"
  -- 12346 pointers: `exec`'s array for the child's 12345 arguments.
  let out ← IO.Process.output
    { cmd := app, args := #["exec-no-memory"],
      env := #[("DYLD_INSERT_LIBRARIES", some faults.toString),
        ("LEAN_POSIX_TEST_REFUSE_MALLOC", some (toString (12346 * 8)))] }
  t.check "exec with no memory for its array says ENOMEM after what, and returns"
    (out.exitCode == 0 && out.stdout == "returned\n" && out.stderr == "x: Cannot allocate memory\n")
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

/-- The pid numbers `kill`, `killNow` and the waits refuse, and a group, which
the first two still signal. -/
def pidNumbers (t : T) : IO Unit := do
  -- In a child behind the guard of `Tests/exec_signal.c`: a library that passed
  -- one of these on would signal this user's processes.
  let guard := ((← IO.appPath).parent.getD ".") / "lean-posix-exec-signal.dylib"
  let out ← IO.Process.output
    { cmd := (← IO.appPath).toString, args := #["refused-pids"],
      env := #[("DYLD_INSERT_LIBRARIES", some guard.toString), ("LEAN_POSIX_TEST_GUARD_PIDS", some "1")] }
  t.check "kill, with signal 0 and 9, and killNow refuse 0, -1 and -2^31 with EINVAL, signalling nothing"
    (out.exitCode == 0 && out.stdout == "0 22 22 22\n-1 22 22 22\n-2147483648 22 22 22\n")
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  let (ir, iw) ← Posix.pipe
  let pid ← spawn #["cat"] #[] ir (setsid := true)
  close ir
  let group := -pid.toInt32
  let there ← kill group 0
  let sent ← killNow group
  close iw
  let end_ ← waitOutcome pid
  t.check "another negative number is a group: kill finds it and killNow ends it"
    (there == 0 && sent == 0 && end_ == .signaled 9) s!"{there} {sent} {repr end_}"
  -- A pid no process has: not the reaped one's, which another may have taken.
  let gone ← killNow 0x7fffffff
  t.check "killNow of a pid no process has is ESRCH" (gone == 3) s!"errno {gone}"
  -- An exited child not yet reaped, which a wait for any child would reap.
  let pid ← spawn #["/bin/sh", "-c", "exit 5"]
  discard <| (← watchExits #[pid]).wait
  for n in ([0, 0x80000000, 0x80000001, 0xffffffff] : List UInt32) do
    let a ← throwsEINVAL (waitpid n)
    let b ← throwsEINVAL (waitOutcome n)
    t.check s!"waitpid and waitOutcome of {n} throw EINVAL" (a && b) s!"{a} {b}"
  let status ← try some <$> waitpid pid catch _ => pure none
  t.check "and reap nothing: the exited child is still there to wait for" (status == some 5) s!"{status}"

def processes (t : T) : IO Unit := do
  let child ← IO.Process.spawn { cmd := "sleep", args := #["60"] }
  let sent ← killNow child.pid.toInt32
  -- Unsent, the wait would last as long as the sleep.
  t.check "killNow of a process is sent" (sent == 0) s!"errno {sent}"
  let code ← child.wait
  t.check "killNow kills the process" (code != 0) s!"exit {code}"
  t.check "execResume of no file gives ENOENT" ((← execResume "/nonexistent/lean-posix") == 2)
  let out ← IO.Process.output { cmd := (← IO.appPath).toString, args := #["exec-fails"] }
  t.check "exec that fails returns and says why" (out.exitCode == 0 && contains out.stderr "lean-posix exec") out.stderr
  let out ← IO.Process.output { cmd := (← IO.appPath).toString, args := #["exec"] }
  t.check "exec becomes the command" (out.stdout == "became\n") out.stdout
  -- A shell ignores SIGINT for the program it executes; `defaultPipe` keeps that
  -- and puts back the SIGPIPE Lean ignores, so the command dies of SIGPIPE alone.
  let out ← IO.Process.output { cmd := "/bin/sh", args := #["-c", "trap '' INT; exec \"$0\" default-pipe", (← IO.appPath).toString] }
  t.check "defaultPipe keeps an ignored SIGINT and puts back SIGPIPE" (out.exitCode == 128 + 13 && out.stdout == "") s!"{out.exitCode} {out.stdout.quote}"
  alarm 0
  -- In a child, as catching SIGALRM changes its disposition.
  let out ← IO.Process.output { cmd := (← IO.appPath).toString, args := #["alarm"] }
  t.check "alarm sends SIGALRM, seen at least 900 ms after a clock read before the call"
    (out.exitCode == 0 && out.stdout == s!"{repr (Except.ok 14 : Except UInt32 UInt32)} true\n")
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  t.check "peakRss is positive" ((← peakRss) > 0)

/-- What `fd` gives until its end, closing it. -/
partial def readAll (fd : UInt32) (acc : ByteArray := .empty) : IO ByteArray := do
  let b ← read fd 4096
  if b.size == 0 then close fd; return acc else readAll fd (acc ++ b)

/-- The identity of `pid`; on an errno the check `name` fails with it and none comes back. -/
def T.identity (t : T) (name : String) (pid : UInt32) : IO (Option ProcessIdentity) := do
  match ← processIdentity pid with
  | .ok i => t.check name true; return some i
  | .error e => t.check name false s!"errno {e}"; return none

/-- Takes the identity of `pid` over and over, at least once, until `r` holds a
byte: how many times it was `want`, and what ended it otherwise, another result
or the child's exit, which `kq` watches (an exited child keeps its identity). -/
partial def identityWhileExec (kq pid r : UInt32) (want : ProcessIdentity) (same : Nat) :
    IO (Nat × Option String) := do
  let got ← processIdentity pid
  unless got == .ok want do return (same, some s!"{repr got}")
  if (← drainNow r).size > 0 then return (same + 1, none)
  match ← kqWait kq true with
  | .ok { exited := #[], .. } => identityWhileExec kq pid r want (same + 1)
  | ev => return (same + 1, some s!"the poll for the child's exit gave {repr ev}")

/-- Process identities: a fork's child has its own and the parent keeps its; an
exec keeps it; an exited process not yet reaped still has it; a reaped one is
ESRCH. Each step waits for what a child says on a pipe or for its exit. -/
def identities (t : T) : IO Unit := do
  let me ← IO.Process.getPID
  if let some mine ← t.identity "processIdentity of this process" me then
    t.check "it has this pid, a boot UUID and the same value again"
      (mine.pid == me && mine.boot.length == 36 && (← processIdentity me) == .ok mine) s!"{repr mine}"
  -- A fork: the shell's background job, which reads the shell's stdin.
  let (ir, iw) ← Posix.pipe
  let (or_, ow) ← Posix.pipe
  let pid ← spawn #["/bin/sh", "-c", "echo ready; read go; exec 3<&0; /bin/cat <&3 & echo $!; wait"] #[] ir ow
  close ir; close ow
  t.check "the forking shell is ready" ((← linesOf or_ 1) == "ready\n")
  if let some before ← t.identity "processIdentity before a fork" pid then
    discard <| writeAll iw (bytes "go\n")
    let child := ((← linesOf or_ 1).trimAscii.toString.toNat?.getD 0).toUInt32
    t.check "the forked cat answers" (← echoed iw or_ "forked\n")
    if let some forked ← t.identity "processIdentity of the forked child" child then
      t.check "a fork's child has an identity of its own, in the same boot"
        (forked.startAbstime != before.startAbstime && forked.pid == child && forked.boot == before.boot)
        s!"{repr before} {repr forked}"
    let after ← processIdentity pid
    t.check "and the parent keeps its own" (after == .ok before) s!"{repr after}"
  close iw; close or_
  discard <| waitpid pid
  -- An exec, the exit and the reap.
  let (ir, iw) ← Posix.pipe
  let (or_, ow) ← Posix.pipe
  let pid ← spawn #["/bin/sh", "-c", "echo ready; read go; exec /bin/cat"] #[] ir ow
  close ir; close ow
  t.check "the shell is ready to exec" ((← linesOf or_ 1) == "ready\n")
  if let some before ← t.identity "processIdentity before an exec" pid then
    discard <| writeAll iw (bytes "go\n")
    t.check "the child exec'd cat" (← echoed iw or_ "one\n")
    let after ← processIdentity pid
    t.check "an exec keeps the identity" (after == .ok before) s!"{repr before} {repr after}"
    close iw
    discard <| (← watchExits #[pid]).wait
    let zombie ← processIdentity pid
    t.check "an exited process not yet reaped keeps it" (zombie == .ok before) s!"{repr zombie}"
    discard <| waitpid pid
    let reaped ← processIdentity pid
    t.check "processIdentity of a reaped process is ESRCH" (reaped == .error 3) s!"{repr reaped}"
  else
    close iw
    discard <| waitpid pid
  close or_
  -- While a child execs 200 times: every read gives the same identity.
  let (ir, iw) ← Posix.pipe
  let (r, w) ← Posix.pipe
  let pid ← spawn #[(← IO.appPath).toString, "exec-loop-start", "200"] #[] ir w
  close ir; close w
  t.check "the exec loop is ready for identities" ((← linesOf r 1) == "ready\n")
  if let some want ← t.identity "processIdentity before the exec loop" pid then
    let kq ← newKq
    let watched ← watchExit kq pid
    t.check "the exec loop's exit is watched" (watched == 0) s!"errno {watched}"
    -- Without the watch, the loop could not tell that the child died.
    if watched == 0 then
      discard <| writeAll iw (bytes "go\n")
      let (same, other) ← identityWhileExec kq pid r want 0
      t.check "processIdentity of a child that execs again and again is always the same" other.isNone
        s!"{same} times, then {other}"
    close kq
  close iw
  let end_ ← waitOutcome pid
  t.check "that exec loop ran to its end" (end_ == .exited 0) s!"{repr end_}"
  close r
  let zero ← processIdentity 0
  let big ← processIdentity 0x80000000
  t.check "processIdentity of pid 0 or above 2^31-1 is EINVAL" (zero == .error 22 && big == .error 22)
  if (← kill 1 0) == 1 then
    let r ← processIdentity 1
    t.check "processIdentity of launchd, root's, is EPERM" (r == .error 1) s!"{repr r}"
  else t.check "skipped: this process may signal launchd (identity)" true

/-- `SpawnRecord.parse`: the two formats, and what is no record. -/
def spawnRecords (t : T) : IO Unit := do
  let boot := "01234567-89AB-CDEF-0123-456789abcdef"
  let id : ProcessIdentity := { boot, pid := 7, startAbstime := 18446744073709551615 }
  let new := SpawnRecord.parse s!"lpr3 7 7 {boot} 18446744073709551615\n"
  t.check "parse reads an identity record" (new == some (.identity id 7) && new.bind (·.sessionLeader?) == some id)
    s!"{repr new}"
  let old := SpawnRecord.parse "7 7 1700000000000000\n"
  t.check "parse reads a record of protocol version 2 as one with a start time, which gives no identity"
    (old == some (.startTime 7 7 1700000000000000) && old.bind (·.sessionLeader?) == none) s!"{repr old}"
  for line in ["", "\n", "7 7 1", s!"lpr3 7 7 {boot} 1", s!"lpr3 7 7 {boot} 1\n\n", s!"lpr3 7 7 {boot} 1\n7 7 1\n",
      "7 7\n", "7 7 1 1\n", "7  7 1\n", "07 7 1\n", "7 7 1_000\n", "7 7 -1\n", "0 7 1\n", "7 0 1\n", "2147483648 7 1\n",
      "7 2147483648 1\n", "7 7 18446744073709551616\n", s!"lpr4 7 7 {boot} 1\n", s!"lpr3 7 7 {boot}\n",
      s!"lpr3 7 7 {boot} 18446744073709551616\n", s!"lpr3 7 7 {boot.dropEnd 1} 1\n",
      "lpr3 7 7 0123456789AB-CDEF-0123-456789abcdef- 1\n", "lpr3 7 7 g1234567-89AB-CDEF-0123-456789abcdef 1\n"] do
    let got := SpawnRecord.parse line
    t.check s!"parse refuses {line.quote}" got.isNone s!"{repr got}"

/-- A session whose leader, a shell, has a member that is not it: a `cat` on the
shell's stdin and stdout, which answers while it lives. With `wait` the leader
waits for it and then becomes a `cat` itself, so a member ended first does not
end it; else it exits. The leader, the member, and the pipes to write to
and read from. -/
def sessionWithMember (wait : Bool) : IO (UInt32 × UInt32 × UInt32 × UInt32) := do
  let (ir, iw) ← Posix.pipe
  let (or_, ow) ← Posix.pipe
  let leader ← spawn #["/bin/sh", "-c", s!"exec 3<&0; /bin/cat <&3 & echo $!{if wait then "; wait; exec /bin/cat <&3" else ""}"]
    #[] ir ow (setsid := true)
  close ir; close ow
  let member := ((← linesOf or_ 1).trimAscii.toString.toNat?.getD 0).toUInt32
  return (leader, member, iw, or_)

/-- What `killSession` refuses by its leader's identity, and what it then ends: a
record of protocol version 2 gives it none; another boot's, and a wrong start,
are refused while a member answers; the right one ends the session; a leader
that is gone leaves its members to be ended. -/
def sessionLeaders (t : T) : IO Unit := do
  let (leader, member, iw, or_) ← sessionWithMember true
  if let some right ← t.identity "processIdentity of a session's leader" leader then
    t.check "the member answers" (← echoed iw or_ "alive\n")
    let start ← processStart leader
    let old := start.toOption.bind fun s => SpawnRecord.parse s!"{leader} {leader} {s}\n"
    t.check "a record of the old format of a live leader gives killSession nothing to end it by"
      (old matches some (.startTime ..) && old.bind (·.sessionLeader?) == none) s!"{repr old}"
    let boot := if right.boot.startsWith "0" then "1" ++ right.boot.drop 1 else "0" ++ right.boot.drop 1
    let stale := SpawnRecord.parse s!"lpr3 {leader} {leader} {boot} {right.startAbstime}\n"
    match stale.bind (·.sessionLeader?) with
    | none => t.check "a record of another boot parses" false s!"{repr stale}"
    | some who =>
      let k ← killSession who
      t.check "killSession refuses a record of another boot" (k == .error .otherBoot) s!"{repr k}"
    t.check "and the member still answers" (← echoed iw or_ "boot\n")
    let k ← killSession { right with startAbstime := right.startAbstime + 1 }
    t.check "killSession refuses a leader identity whose pid another process holds"
      (k == .error .otherLeader) s!"{repr k}"
    t.check "and the member still answers after that" (← echoed iw or_ "leader\n")
    let k ← killSession right
    t.check "killSession with the right identity ends the leader and the member"
      (k == .ok { killed := 2, refused := #[], left := #[] }) s!"{repr k}"
    -- Its stdin still open, so nothing but the kill ends it.
    let w ← watchExits #[leader, member]
    t.check "and both have exited" (w.gone == #[leader, member]) s!"{w.gone} {w.watching}"
  close iw
  let end_ ← waitOutcome leader
  t.check "that leader died of SIGKILL" (end_ == .signaled 9) s!"{repr end_}"
  t.check "and every holder of its pipe's write end is gone" ((← readAll or_).size == 0)
  -- A leader gone, reaped: no process holds its pid, and its member is ended.
  let (leader, member', iw, or_) ← sessionWithMember false
  let who ← t.identity "processIdentity of a leader about to exit" leader
  let end_ ← waitOutcome leader
  t.check "that leader exited and is reaped" (end_ == .exited 0) s!"{repr end_}"
  t.check "its member answers without it" (member' != member && (← echoed iw or_ "orphan\n"))
  if let some who := who then
    let k ← killSession who
    t.check "killSession ends the members of a leader that is gone"
      (k == .ok { killed := 1, refused := #[], left := #[] }) s!"{repr k}"
    let w ← watchExits #[member']
    t.check "and that member has exited, its stdin still open" (w.gone == #[member']) s!"{w.gone} {w.watching}"
  close iw
  t.check "and every holder of that pipe's write end is gone" ((← readAll or_).size == 0)

/-- What the token `killSession` builds rests on, for this process and a child
that has executed its program: the declaration of `c/uniqid.h` against the
running kernel. -/
def pidVersions (t : T) : IO Unit := do
  let self ← pidVersionLayout (← IO.Process.getPID)
  t.check "this process's pid version is where a built token takes it, and its token holds it there" (self == 0)
    s!"{self}"
  let (ir, iw) ← Posix.pipe
  let (or_, ow) ← Posix.pipe
  let child ← spawn #["/bin/cat"] #[] ir ow
  close ir; close ow
  t.check "the child answers" (← echoed iw or_ "alive\n")
  let other ← pidVersionLayout child
  t.check "and a child's" (other == 0) s!"{other}"
  close iw
  discard <| waitpid child
  close or_

/-- What `killSession` does with a member whose token it cannot take or whose
signal fails, each in a process with the calls interposed (`tests kill-faults`,
`Tests/exec_signal.c`): a session of one `cat`, which answers after a call that
left it alive and has died of SIGKILL after one that did not. A `kill` of it by
pid would end that process with status 4, a wait for a member sent no signal with
5, a lookup before a refused signal's second send with 6, calls out of the
order lookup, watch, signal (which keeps the watch on the process signalled) with
10, a read of its pid version when its lookup is not refused with 11, and a
refused signal sent again by another token with 12. What the library says it did
(`said`) shows which path gave a result two paths give: the sends, the read of
the version, and the kernel's own answer to a built token; a listing that names it twice ends it with 7, before `killSession`, which
would wait for ever.

A listing that fails (0 from `proc_listallpids`, with errno or none) is an error
of `sessionMembers` and `killSession`, never an empty session: at the first
listing the member lives on, at a later one the errno follows the kill. -/
def killFaults (t : T) : IO Unit := do
  let self ← IO.appPath
  let lib := (self.parent.getD ".") / "lean-posix-exec-signal.dylib"
  -- One faulted `killSession` of a fresh session: `says pid` is what
  -- `sessionMembers` and it give, `dies` whether the member has had SIGKILL.
  let faulty (fault : String) (rounds : Nat) (dies : Bool)
      (says : UInt32 → Except UInt32 (Array UInt32) × Except SessionKillError SessionKill) (what : String) :
      IO Unit := do
    let (ir, iw) ← Posix.pipe
    let (or_, ow) ← Posix.pipe
    let pid ← spawn #["/bin/cat"] #[] ir ow (setsid := true)
    close ir; close ow
    if let some who ← t.identity s!"processIdentity of a leader for {fault}" pid then
      let out ← IO.Process.output
        { cmd := self.toString,
          args := #["kill-faults", toString pid, who.boot, toString who.startAbstime, toString rounds],
          env := #[("DYLD_INSERT_LIBRARIES", some lib.toString), ("LEAN_POSIX_TEST_KILL_PID", some (toString pid)),
            ("LEAN_POSIX_TEST_KILL_FAULT", some fault)] }
      let (members, want) := says pid
      let refusedSend := "refused signal sent\n"
      let built (r : Nat) := s!"built token signalled: {r}\n"
      let said : Option String := match fault with
        | "signal-eperm" | "lookup-refused-signal-eperm" => some (refusedSend ++ refusedSend)
        | "lookup-refused-signal-eperm-once" => some (refusedSend ++ built 0)
        | "lookup-refused" => some (built 0)
        | "lookup-refused-version-short" => some "version read short\n"
        | "lookup-refused-version-altered" => some (built 3)
        | "listing-full-once" => some "probe: listing full\nprobe: listing again, larger\n"
        -- `sessionMembers`' sixteen tries, then `killSession`'s.
        | "listing-full" =>
          let tries := "probe: listing full\n" ++ String.join (List.replicate 15 "probe: listing full, larger\n")
          some (tries ++ tries)
        | _ => none
      t.check s!"killSession: {what}"
        (out.exitCode == 0 && out.stdout == s!"{reprStr members}\n{reprStr want}\n"
          && (fault != "listed-twice" || contains out.stderr "listed twice")
          && said.all (· == out.stderr))
        s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
      if !dies then t.check s!"and the member answers ({fault})" (← echoed iw or_ "alive\n")
    close iw
    let end_ ← waitOutcome pid
    t.check s!"and that member ended as it should ({fault}, {rounds} rounds)"
      (end_ == if dies then .signaled 9 else .exited 0) s!"{repr end_}"
    close or_
  for (fault, rounds, killed, refused, left, what) in
      [("signal-eperm", 100, 0, true, false, "a signal refused with EPERM is reported, not counted"),
       ("lookup-refused", 100, 1, false, false, "a member whose token is refused is ended by one built from its pid version"),
       ("lookup-refused-version-short", 100, 0, true, false,
         "a member given no token and no whole pid version is reported with EPERM, not signalled"),
       ("lookup-refused-version-altered", 1, 0, false, true,
         "a built token with another pid version is ESRCH to the kernel: not waited for, and left"),
       ("lookup-refused-signal-eperm", 100, 0, true, false, "a built token's signal refused with EPERM is reported"),
       ("lookup-refused-signal-eperm-once", 1, 1, false, false, "a built token's EPERM is sent once more, which ends it"),
       ("lookup-passing", 3, 0, false, true, "a member that gives no token in passing is left, not waited for"),
       ("lookup-passing-once", 100, 1, false, false, "one that gives no token once is listed again, and ended"),
       ("signal-eagain", 100, 0, true, false, "a signal's EAGAIN is a refusal"),
       ("signal-esrch-once", 1, 0, false, true, "a member whose token is dead by the signal is not waited for, and left"),
       ("signal-esrch-once", 100, 1, false, false, "and the next round ends it"),
       ("signal-eperm-once", 1, 1, false, false, "a signal's EPERM is sent once more, which ends it"),
       ("listed-twice", 100, 1, false, false, "a pid the listing gives twice is one member"),
       ("refused-pid-reused", 100, 1, true, false, "a refused pid that another process then holds is tried, not passed by"),
       ("listing-full-once", 100, 1, false, false, "a listing that fills its buffer is made again with a larger one")] do
    let errno : UInt32 := if fault == "signal-eagain" then 35 else 1
    faulty fault rounds (killed != 0) (fun pid =>
      (.ok #[pid],
        .ok { killed, refused := if refused then #[(pid, errno)] else #[], left := if left then #[pid] else #[] })) what
  for (fault, errno, what) in
      [("listing-count", 1, "a failed count of the pids is its errno, not an empty session"),
       ("listing-fill", 1, "a failed fill of the pids is its errno, not an empty session"),
       ("listing-count-silent", 5, "a count of no pids with no errno is EIO"),
       ("listing-fill-silent", 5, "a fill of no pids with no errno is EIO, whatever errno held"),
       ("listing-full", 35, "listings that fill every buffer, each larger, end in EAGAIN after sixteen tries")] do
    faulty fault 100 false (fun _ => (.error errno, .error (.errno errno))) what
  faulty "listing-later" 100 true (fun pid => (.ok #[pid], .error (.errno 1)))
    "a listing that fails after a round that killed is its errno"

/-- A member that is a setuid program, `top` of root's, a child or a grandchild
of the leader of a session of this user's: macOS refuses its token, and
`killSession` ends it with the rest, by a token it builds. The shells say `top`'s
pid, close their stdout and wait in `read`, which neither execs nor ends with
`top`; `top`'s first output says it runs, and an end of file in its place that it
does not. -/
def setuidMember (t : T) : IO Unit := do
  let start := "/usr/bin/top -l 0 -s 1 2>/dev/null & echo $! >&2; exec >&-; read x"
  for (what, script, size) in
      [("child", start, 1), ("grandchild", s!"exec 3<&0; /bin/sh -c '{start}' <&3 & exec >&-; read x", 2)] do
    let (ir, iw) ← Posix.pipe
    let (r, w) ← Posix.pipe
    let (er, ew) ← Posix.pipe
    let leader ← spawn #["/bin/sh", "-c", script] #[] ir w ew (setsid := true)
    close ir; close w; close ew
    let top := ((← linesOf er 1).trimAscii.toString.toNat?.getD 0).toUInt32
    let first ← read r 64
    let members := ((← sessionMembers leader).toOption.getD #[]).filter (· != leader)
    -- Whatever fails, nothing is left to wait for.
    let cleanUp : IO Unit := do
      for p in members do discard <| killNow p.toInt32
      discard <| killNow leader.toInt32
    let identity ← t.identity s!"processIdentity of the leader of a setuid {what}" leader
    let there := first.size > 0 && members.size == size && members.contains top
    t.check s!"a session with a leader and a setuid {what} that runs" there s!"members {members}, top {top}"
    match identity, there with
    | some who, true =>
      match ← processAuditToken top with
      | .ok _ =>
        t.check s!"skipped: this process may take a setuid program's token ({what})" true
        let ended := match ← killSession who with
          | .ok k => k.refused.isEmpty && k.left.isEmpty
          | .error _ => false
        unless ended do cleanUp
      | .error e =>
        t.check s!"macOS refuses the token of the setuid {what}" (e == 1) s!"errno {e}"
        let k ← killSession who
        let want : Except SessionKillError SessionKill :=
          .ok { killed := size + 1, refused := #[], left := #[] }
        t.check s!"killSession ends a setuid {what} with its session" (k == want) s!"{repr k}"
        if k != want then cleanUp
        else
          let watched ← watchExits #[top]
          t.check s!"and the setuid {what} has exited" (watched.gone == #[top]) s!"{watched.gone} {watched.watching}"
    | _, _ => cleanUp
    close iw
    discard <| waitpid leader
    close r; close er

/-- `killSession`: a session whose processes fork and exit while it is ended; a
session whose leader has exited, its member in a process group of its own; a
session of root's, every member refused; the sessions it refuses to name. Each
step waits for what a child says on a pipe or for an exit, never for a time. -/
def sessions (t : T) : IO Unit := do
  -- Forks and exits during the kill: the leader starts a `sleep` and a `true` per
  -- turn and says "started" after five turns, then keeps forking.
  let (r, w) ← Posix.pipe
  let loop := "i=0; while [ $i -lt 100 ]; do /bin/sleep 100 & /usr/bin/true & i=$((i+1)); \
    if [ $i -eq 5 ]; then echo started; fi; done; wait"
  let leader ← spawn #["/bin/sh", "-c", loop] (stdout := w) (setsid := true)
  close w
  let said ← linesOf r 1
  let some forking ← t.identity "processIdentity of the forking leader" leader
    | discard <| killNow (0 - leader.toInt32); discard <| waitpid leader; close r
  let before ← sessionMembers leader
  t.check "sessionMembers lists a forking session's processes"
    (said == "started\n" && match before with | .ok m => m.contains leader && m.size ≥ 2 | .error _ => false)
    s!"{said.quote} {repr before}"
  let k ← killSession forking
  t.check "killSession ends a session whose processes fork and exit meanwhile"
    (match k with | .ok k => k.killed ≥ 2 && k.refused.isEmpty && k.left.isEmpty | .error _ => false) s!"{repr k}"
  let after ← sessionMembers leader
  t.check "and no member is left" (after == .ok #[]) s!"{repr after}"
  let end_ ← waitOutcome leader
  t.check "the leader died of SIGKILL" (end_ == .signaled 9) s!"{repr end_}"
  t.check "every holder of the pipe's write end is gone" ((← readAll r).size == 0)
  -- An exited leader, not reaped: its job, in a process group of its own (`set -m`),
  -- keeps the session.
  let (r, w) ← Posix.pipe
  let leader ← spawn #["/bin/sh", "-c", "set -m; /bin/sleep 100 & echo $!"] (stdout := w) (setsid := true)
  close w
  let identity ← t.identity "processIdentity of the leader that exits" leader
  let line ← linesOf r 1
  let job := (line.trimAscii.toString.toNat?.getD 0).toUInt32
  let some exiting := identity
    | if job > 1 && job ≤ 0x7fffffff then discard <| killNow job.toInt32
      discard <| waitpid leader; close r
  discard <| (← watchExits #[leader]).wait
  let members ← sessionMembers leader
  t.check "an exited leader not yet reaped is no member; its job in a group of its own is"
    (members == .ok #[job]) s!"{repr members} job {job}"
  let k ← killSession exiting
  t.check "killSession ends the session of an exited leader"
    (k == .ok { killed := 1, refused := #[], left := #[] }) s!"{repr k}"
  let gone ← processStart job
  t.check "its job has exited" (gone matches .error 3) s!"{repr gone}"
  let end_ ← waitOutcome leader
  t.check "the leader had exited by itself" (end_ == .exited 0) s!"{repr end_}"
  close r
  let .ok me ← processIdentity (← IO.Process.getPID) | t.check "processIdentity of the tests" false
  -- A session of root's: notifyd, which launchd starts in a session of its own,
  -- leads one, which this user may not read. Only when notifyd leads it and this process may signal none of its
  -- members (so not as root) is it asked to end it. A session gains members only
  -- by a member's fork (setsid makes a new one, setpgid stays in the caller's), and
  -- notifyd starts no programs, so the members checked are the ones killSession
  -- finds; a process of root's cannot become this user's to signal unless it
  -- gives up root itself.
  let out ← IO.Process.output { cmd := "/usr/bin/pgrep", args := #["-x", "notifyd"] }
  match out.stdout.trimAscii.toString.toNat? with
  | none => t.check "one notifyd runs, to try a session of root's" false out.stdout.quote
  | some n =>
    let sid := n.toUInt32
    let members ← sessionMembers sid
    let mine ← match members with
      | .ok m => do
        let any ← m.anyM fun p => return (← kill p.toInt32 0) != 1
        pure (any || !m.contains sid)
      | .error _ => pure true
    if mine then
      t.check "skipped: a member of notifyd's session may be signalled by this process" true s!"{repr members}"
    else
      -- No identity of it is to be had; one of this boot with its pid stands for it.
      let k ← killSession { me with pid := sid, startAbstime := 0 }
      let still ← sessionMembers sid
      t.check "killSession of a session whose leader this user may not read fails with EPERM, and kills none"
        (k == .error (.leaderUnreadable 1) && still == members) s!"{repr k} {repr still}"
  t.check "killSession refuses session 0 and launchd's"
    ((← killSession { me with pid := 0 }) == .error (.errno 22)
      && (← killSession { me with pid := 1 }) == .error (.errno 22))
  let (r, w) ← Posix.pipe
  let pid ← spawn #[(← IO.appPath).toString, "own-session"] (stdout := w) (setsid := true)
  close w
  let said := text (← readAll r)
  discard <| waitpid pid
  t.check "killSession refuses the caller's own session" (said == "22\n") said.quote

/-- `trySpawn argv` with stdout on a pipe: what it printed and its status. -/
def spawned (argv : Array String) (env : Array String := #[]) (stdin := inherit) (setsid := false) :
    IO (Except SpawnFailure (String × UInt32)) := do
  let (r, w) ← Posix.pipe
  let res ← trySpawn argv env stdin w inherit setsid
  close w
  match res with
  | .error f => close r; return .error f
  | .ok pid =>
    let out := text (← readAll r)
    return .ok (out, ← waitpid pid)

/-- `trySpawn argv` with `cwd` and stdout on a pipe, maybe with `record` or
`keep`: what it printed and its status. -/
def spawnedIn (argv : Array String) (cwd : Option System.FilePath) (record : Option UInt32 := none)
    (keep : Option (Array UInt32) := none) : IO (Except SpawnFailure (String × UInt32)) := do
  let (r, w) ← Posix.pipe
  let res ← trySpawn argv #[] inherit w inherit (record := record) (keep := keep) (cwd := cwd)
  close w
  match res with
  | .error f => close r; return .error f
  | .ok pid =>
    let out := text (← readAll r)
    return .ok (out, ← waitpid pid)

/-- The effective user id: root's, 0, searches a directory whatever its mode. -/
@[extern c inline "({ extern unsigned geteuid(void); lean_io_result_mk_ok(lean_box_uint32(geteuid())); })"]
opaque effectiveUid : IO UInt32

/-- `cwd`: the child starts in the directory given, directly and through the
helper, a relative program path looked up from there; the caller's directory
without it, and the caller's own unchanged; a directory that cannot be entered
fails the spawn at `chdir` with its errno and runs nothing; the child holds no
descriptor of the directory, and its 0 stays closed when the caller's is; the
caller keeps none either. -/
def spawnCwd (t : T) (dir : System.FilePath) : IO Unit := do
  let wd := dir / "wd"
  IO.FS.createDirAll wd
  let real ← IO.FS.realPath wd
  let here ← IO.FS.realPath (← IO.currentDir)
  let r ← spawnedIn #["/bin/pwd", "-P"] (some wd)
  t.check "cwd: the child runs in the directory given" (r == .ok (s!"{real}\n", 0)) s!"{repr r} want {real}"
  let r ← spawnedIn #["/bin/pwd", "-P"] none
  t.check "without cwd, the child runs in the caller's directory" (r == .ok (s!"{here}\n", 0)) s!"{repr r} want {here}"
  let after ← IO.FS.realPath (← IO.currentDir)
  t.check "and the caller's directory is left as it is" (after == here) s!"{after}"
  IO.FS.writeFile (wd / "lean-posix-here") "#!/bin/sh\necho here\n"
  discard <| IO.Process.output { cmd := "chmod", args := #["+x", (wd / "lean-posix-here").toString] }
  let r ← spawnedIn #["./lean-posix-here"] (some wd)
  t.check "a relative program path is looked up from cwd" (r == .ok ("here\n", 0)) s!"{repr r}"
  -- Through the helper: a record spawn starts the helper in cwd, which executes the program there.
  let .ok fd ← lockFile (dir / "record-cwd") false | t.check "lockFile takes the record's lock" false
  let r ← spawnedIn #["/bin/pwd", "-P"] (some wd) (record := some fd)
  unlock fd
  t.check "cwd with record: the program runs in the directory given" (r == .ok (s!"{real}\n", 0)) s!"{repr r}"
  -- What cannot be entered: no program runs, the spawn fails at chdir with the errno.
  let ran := dir / "cwd-ran"
  let file := dir / "cwd-file"
  IO.FS.writeFile file ""
  let closed := dir / "cwd-closed"
  IO.FS.createDirAll closed
  discard <| IO.Process.output { cmd := "chmod", args := #["600", closed.toString] }
  let root := (← effectiveUid) == 0
  if root then t.check "skipped: root searches a directory without search permission" true
  for (name, at_, errno) in [("missing", dir / "cwd-missing", (2 : UInt32)), ("a file", file, 20)]
      ++ (if root then [] else [("without search permission", closed, 13)]) do
    let r ← trySpawn #["/usr/bin/touch", ran.toString] (cwd := some at_)
    t.check s!"a cwd {name} fails the spawn at chdir with its errno, and runs nothing"
      (r == .error { stage := "chdir", errno } && !(← ran.pathExists)) s!"{repr r}"
  discard <| IO.Process.output { cmd := "chmod", args := #["700", closed.toString] }
  let r ← trySpawn #[(dir / "missing").toString] (cwd := some (dir / "cwd-missing"))
  t.check "with a cwd missing and a program missing, chdir is said" (r == .error { stage := "chdir", errno := 2 }) s!"{repr r}"
  match ← (spawn #["true"] (cwd := some (dir / "cwd-missing"))).toBaseIO with
  | .error e => t.check "spawn throws why: chdir" (contains (toString e) "chdir: No such file or directory") (toString e)
  | .ok _ => t.check "spawn throws why: chdir" false
  -- With the caller's 0 closed: the child's 0 stays closed, and it runs in the directory.
  let out ← IO.Process.output { cmd := (← IO.appPath).toString, args := #["cwd-closed-stdin", wd.toString] }
  let lines := out.stdout.splitOn "\n"
  t.check "cwd with the caller's 0 closed: the child's 0 stays closed, with keep too, and it runs in the directory"
    (out.exitCode == 0 && match lines with
      | [zero, pwd, ""] => zero == "0 closed" && pwd == real.toString
      | _ => false) s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  -- No descriptor of the directory is left in the caller, whether the spawn ran or failed after it.
  -- The spawn opens no other descriptor, so a leaked one would hold the lowest free number.
  let lowest : IO (UInt32 × UInt32) := do
    let (a, b) ← Posix.pipe
    close a; close b
    return (a, b)
  let before ← lowest
  let r ← trySpawn #[(dir / "missing").toString] (cwd := some wd)
  let afterFailed ← lowest
  let r2 ← trySpawn #["true"] (cwd := some wd)
  let afterRan ← lowest
  if let .ok pid := r2 then discard <| waitpid pid
  t.check "cwd: the caller keeps no descriptor of the directory, after a spawn that failed and one that ran"
    (r == .error { stage := "exec", errno := 2 } && r2 matches .ok _ && afterFailed == before && afterRan == before)
    s!"{repr r} {repr r2}; before {before}, after {afterFailed} {afterRan}"
  -- The directory's descriptor reaches neither the program nor, with keep, past the kept ones.
  let limit := 64
  let line (r : Except SpawnFailure (String × UInt32)) : List Nat :=
    match r with
    | .ok (out, 0) => (out.trimAscii.toString.splitOn " ").filterMap String.toNat?
    | _ => []
  let app := (← IO.appPath).toString
  let without := line (← spawnedIn #[app, "open-fds", toString limit] none)
  let with_ := line (← spawnedIn #[app, "open-fds", toString limit] (some wd))
  t.check "cwd: the child holds no descriptor of the directory" (with_ == without && with_.contains 1)
    s!"with cwd {with_}, without {without}"
  let without := line (← spawnedIn #[app, "open-fds", toString limit] none (keep := some #[]))
  let with_ := line (← spawnedIn #[app, "open-fds", toString limit] (some wd) (keep := some #[]))
  t.check "cwd with keep: the same descriptors as without cwd" (with_ == without && with_.contains 1)
    s!"with cwd {with_}, without {without}"

/-- The C harness next to these tests, whose `signals` says the signal actions
and mask it started with. -/
def signalProbe : IO String := do
  return (((← IO.appPath).parent.getD ".") / "lean-posix-term-job").toString

/-- The signals the calling thread blocks, 1 to 31, as `signalProbe` writes
them. -/
def blockedList : IO String := do
  let held ← ((List.range 31).map fun n => (n + 1).toUInt32).filterM blocked
  return "blocked" ++ String.join (held.map fun s => s!" {s}")

/-- `tests spawn-signals RECORD`: a parent that ignores SIGHUP (1) and SIGTSTP
(18), SIGPIPE (13) as Lean does, and blocks SIGUSR1 (30), says what a child
spawned by each path gets, then what it has itself afterwards. -/
def spawnSignalsParent (record : String) : IO UInt32 := do
  if (← ignoreSignal 1) || (← ignoreSignal 18) || (← blockSignal 30) then return 2
  let probe ← signalProbe
  -- Its own mask before any spawn.
  IO.println s!"before: {← blockedList}"
  let (m, s) ← match ← openPty with
    | .ok p => pure p
    | .error _ => return 3
  let .ok fd ← lockFile record false | return 4
  let run (name : String) (spawned : IO (Except SpawnFailure UInt32)) : IO Unit := do
    IO.print s!"{name}: "
    (← IO.getStdout).flush
    match ← spawned with
    | .ok pid => unless (← waitpid pid) == 0 do IO.println "failed"
    | .error f => IO.println s!"{f.stage} {f.errno}"
    (← IO.getStdout).flush
  run "direct" (trySpawn #[probe, "signals"])
  run "setsid, keep" (trySpawn #[probe, "signals"] (setsid := true) (keep := some #[]))
  run "record" (trySpawn #[probe, "signals"] (record := some fd))
  run "ctty" (trySpawn #[probe, "signals"] (stdin := s) (setsid := true) (ctty := true))
  unlock fd
  close s; close m
  IO.println s!"parent: 1 {← disposition 1} 13 {← disposition 13} 18 {← disposition 18} {← blockedList}"
  return 0

/-- `tests spawn-task-signals`: from `main`, from a task of Lean's pool and from
one on a thread of its own, the mask the spawning thread was found with, the mask
it spawns with, and what its child gets. Each task adds a signal of its own to its
thread's mask before it spawns, SIGUSR1 (30) in the pool and SIGUSR2 (31) on the
dedicated thread, so that its child's mask is told from an empty one, and from
`main`'s unless the tests start with that signal blocked. -/
def spawnTaskSignals : IO UInt32 := do
  let probe ← signalProbe
  let one (name : String) (adds : Option UInt32) : IO Unit := do
    let found ← blockedList
    if let some sig := adds then
      if ← blockSignal sig then throw (IO.userError s!"blocking {sig}")
    let mask ← blockedList
    let said ← match ← spawned #[probe, "signals"] with
      | .ok (out, 0) => pure out
      | r => pure s!"{repr r}\n"
    IO.print s!"{name}|{found}|{mask}|{said}"
    (← IO.getStdout).flush
  one "main" none
  IO.ofExcept (← IO.asTask (one "pool" (some 30))).get
  IO.ofExcept (← IO.asTask (prio := .dedicated) (one "dedicated" (some 31))).get
  return 0

/-- What a spawned child gets of the parent's signals: SIGPIPE and SIGTSTP at
their defaults, every other ignored signal and the spawning thread's mask
inherited, directly and through the helper; the parent's own left as they are;
and the helper, which ignores SIGPIPE until its exec, still says a failure when
the reader of what it writes is gone. -/
def spawnSignals (t : T) (dir : System.FilePath) : IO Unit := do
  let self := (← IO.appPath).toString
  let out ← IO.Process.output { cmd := self, args := #["spawn-signals", (dir / "record-signals").toString] }
  let child := "1 ign 13 dfl 18 dfl blocked"
  let lines := out.stdout.splitOn "\n"
  -- The parent's mask before its first spawn: SIGUSR1, which it blocked, beside
  -- whatever the tests started with.
  let mask := (lines[0]?.getD "").splitOn "before: blocked" |>.getD 1 ""
  t.check "a spawned child starts with SIGPIPE and SIGTSTP at their defaults, an ignored SIGHUP and a blocked signal inherited, on each path, and the parent's are left as they are"
    (out.exitCode == 0 && (mask.splitOn " ").contains "30"
      && lines == s!"before: blocked{mask}"
        :: ["direct", "setsid, keep", "record", "ctty"].map (fun n => s!"{n}: {child}{mask}")
        ++ [s!"parent: 1 ign 13 ign 18 ign blocked{mask}", ""])
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  let out ← IO.Process.output { cmd := self, args := #["spawn-task-signals"] }
  let ok (line : String) (name : String) (added : Option String) : Bool :=
    match line.splitOn "|" with
    | [n, found, mask, said] =>
      let has (m sig : String) := (m.splitOn " ").contains sig
      n == name && said.endsWith s!" 13 dfl 18 dfl {mask}" && !has found "13" && !has found "18"
        && added.all (has mask)
    | _ => false
  let lines := out.stdout.splitOn "\n"
  t.check "a child spawned from main or from a Lean task gets the spawning thread's mask, and no such thread is found blocking SIGPIPE or SIGTSTP"
    (out.exitCode == 0 && lines.length == 4 && ok (lines[0]?.getD "") "main" none
      && ok (lines[1]?.getD "") "pool" (some "30") && ok (lines[2]?.getD "") "dedicated" (some "31"))
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  -- The record written to a pipe with no reader: the helper says so and runs nothing.
  let ran := dir / "signals-ran"
  let (r, w) ← Posix.pipe
  close r
  let res ← trySpawn #["/usr/bin/touch", ran.toString] (record := some w)
  close w
  t.check "a record to a pipe with no reader fails the spawn at record with EPIPE, and runs nothing"
    (res == .error { stage := "record", errno := 32 } && !(← ran.pathExists)) s!"{repr res}"
  -- The helper run by hand: its caller stops reading after the greeting, then
  -- lets it go on to an exec that fails, whose report has no reader.
  let helper := (((← IO.appPath).parent.getD ".") / cttyHelperName).toString
  let (rr, rw) ← Posix.pipe
  let (gr, gw) ← Posix.pipe
  let pid ← spawn #[helper, "--lean-posix-ctty-v5", toString rw, toString gr, "0", "0", "0", "1",
    (dir / "missing").toString, "missing"] (keep := some #[rw, gr])
  close rw; close gr
  let greeting := text (← read rr 8)
  close rr
  close gw
  let end_ ← waitOutcome pid
  t.check "the helper whose report of a failed exec has no reader exits 127, not ended by SIGPIPE"
    (greeting == "lpctty5\n" && end_ == .exited 127) s!"{greeting.quote} {repr end_}"

def spawns (t : T) (dir : System.FilePath) : IO Unit := do
  let r ← spawned #["echo", "hi"]
  t.check "spawn runs a program found on PATH, its stdout on a pipe" (r == .ok ("hi\n", 0)) s!"{repr r}"
  let r ← spawned #["/bin/sh", "-c", "echo \"$RRX\"; exit 3"] #["RRX=given"]
  t.check "spawn adds env's entries, and waitpid gives the exit status" (r == .ok ("given\n", 3)) s!"{repr r}"
  let home := (← IO.getEnv "HOME").getD ""
  let r ← spawned #["/bin/sh", "-c", "echo \"$HOME\""] #["HOME=replaced"]
  t.check "an entry of env replaces the parent's of its name" (r == .ok ("replaced\n", 0)) s!"{repr r} {home}"
  let r ← spawned #["/bin/sh", "-c", "echo \"${HOME-none}\""] #["HOME"]
  t.check "an entry of env without = removes the parent's of its name" (r == .ok ("none\n", 0)) s!"{repr r}"
  let r ← spawned #["/bin/sh", "-c", "kill -9 $$"]
  t.check "waitpid gives 128 plus the signal that ended the child" (r == .ok ("", 137)) s!"{repr r}"
  let r ← spawned #["cat"] (stdin := devNull)
  t.check "devNull puts a stream on /dev/null" (r == .ok ("", 0)) s!"{repr r}"
  -- With the caller's 0 closed, the number /dev/null would take is the child's
  -- stdin's, put there before /dev/null is put on its stdout.
  let out ← IO.Process.output { cmd := (← IO.appPath).toString, args := #["devnull-closed-stdin"] }
  t.check "devNull with the caller's 0 closed and an explicit stdin: the child's stdout is /dev/null"
    (out.exitCode == 0) s!"{out.exitCode} {out.stderr.quote}"
  let r ← spawned #["/bin/sh", "-c", "ps -o pgid= -p $$ | tr -d ' '; echo $$"] (setsid := true)
  let leads := match r with
    | .ok (out, 0) => match out.splitOn "\n" with | [g, p, ""] => g == p | _ => false
    | _ => false
  t.check "setsid makes the child lead its process group" leads s!"{repr r}"
  -- The failed execs Lean's spawn cannot tell from a death.
  let r ← spawned #[(dir / "missing").toString]
  t.check "a missing program fails its exec with ENOENT" (r == .error { stage := "exec", errno := 2 }) s!"{repr r}"
  let r ← spawned #["lean-posix-no-such-program"]
  t.check "and so does a name on no directory of PATH" (r == .error { stage := "exec", errno := 2 }) s!"{repr r}"
  IO.FS.writeFile (dir / "plain") "echo ran\n"
  let r ← spawned #[(dir / "plain").toString]
  t.check "a file without the execute bit fails its exec with EACCES" (r == .error { stage := "exec", errno := 13 }) s!"{repr r}"
  IO.FS.writeFile (dir / "orphan") "#!/nonexistent/interpreter\necho ran\n"
  discard <| IO.Process.output { cmd := "chmod", args := #["+x", (dir / "orphan").toString] }
  let r ← spawned #[(dir / "orphan").toString]
  t.check "a script whose interpreter is missing fails its exec with ENOENT" (r == .error { stage := "exec", errno := 2 }) s!"{repr r}"
  IO.FS.writeFile (dir / "headless") "echo ran\n"
  discard <| IO.Process.output { cmd := "chmod", args := #["+x", (dir / "headless").toString] }
  let r ← spawned #[(dir / "headless").toString]
  t.check "a script with no #! fails its exec with ENOEXEC, run by no shell" (r == .error { stage := "exec", errno := 8 }) s!"{repr r}"
  -- PATH: a directory whose program cannot be executed is passed for a later one, and
  -- EACCES is said when no directory has one that runs.
  let bin := dir / "bin"
  IO.FS.createDirAll bin
  IO.FS.writeFile (bin / "lean-posix-echo") "echo ran\n"
  t.check "candidates follow PATH, an empty entry the current directory"
    (candidates "x" (some "/a::/b") == #["/a/x", "./x", "/b/x"] && candidates "/a/x" (some "/b") == #["/a/x"]
      && candidates "x" none == #["/usr/bin/x", "/bin/x"] && candidates "" (some "/a") == #[])
  -- Looked up on the PATH of the process that spawns: the tests, run again with it.
  let r ← spawned #[(← IO.appPath).toString, "path-eacces"] #[s!"PATH={bin}"]
  t.check "a name found only without the execute bit fails with EACCES" (r == .ok ("exec 13\n", 0)) s!"{repr r}"
  IO.FS.writeFile (dir / "lean-posix-echo") "#!/bin/sh\necho ran\n"
  discard <| IO.Process.output { cmd := "chmod", args := #["+x", (dir / "lean-posix-echo").toString] }
  let r ← spawned #[(← IO.appPath).toString, "path-eacces"] #[s!"PATH={bin}:{dir}"]
  t.check "and is passed for a later directory's that runs" (r == .ok ("ran\n", 0)) s!"{repr r}"
  -- A setup step that fails before the exec is said with its step.
  let r ← trySpawn #["true"] #[] 999
  t.check "a descriptor that is not open fails the setup at dup2" (r == .error { stage := "dup2", errno := 9 }) s!"{repr r}"
  -- A source closed just before: the result pipe the spawn makes would take its number.
  let (cr, cw) ← Posix.pipe
  close cr
  let r ← trySpawn #["true"] #[] cr
  close cw
  t.check "a closed source is refused, not taken for a descriptor the spawn makes" (r == .error { stage := "dup2", errno := 9 }) s!"{repr r}"
  let r ← trySpawn #[]
  t.check "no program is ENOENT" (r == .error { stage := "exec", errno := 2 }) s!"{repr r}"
  let (rd, wr) ← Posix.pipe
  let res ← trySpawn #["/bin/sh", "-c", "echo out; echo err >&2"] #[] inherit wr wr
  close wr
  let both := text (← readAll rd)
  if let .ok pid := res then discard <| waitpid pid
  t.check "one descriptor can be stdout and stderr both" (both == "out\nerr\n") both.quote
  let refused ← (do discard <| trySpawn #["true"] #[] 1; pure false) <|> pure true
  t.check "a descriptor 0, 1 or 2 is refused before anything starts" refused
  match ← (spawn #[(dir / "plain").toString]).toBaseIO with
  | .error e => t.check "spawn throws why: cannot execute" (contains (toString e) "cannot execute" && contains (toString e) "Permission denied") (toString e)
  | .ok _ => t.check "spawn throws why: cannot execute" false
  -- writeAll: every byte through a pipe, and EPIPE once its reader is gone.
  let (r, w) ← Posix.pipe
  let (o, ow) ← Posix.pipe
  let pid ← spawn #["cat"] #[] r ow
  close r; close ow
  let big := String.ofList (List.replicate 200000 'x')
  let wrote ← IO.asTask (do let e ← writeAll w big.toUTF8; close w; pure e)
  let got ← readAll o
  t.check "writeAll writes every byte, past a full pipe" ((← IO.ofExcept wrote.get) == 0 && got.size == 200000) s!"{got.size}"
  discard <| waitpid pid
  let (r, w) ← Posix.pipe
  close r
  t.check "writeAll to a pipe with no reader gives EPIPE" ((← writeAll w "x".toUTF8) == 32)
  close w
  t.check "waitpid of no child throws" ((← (waitpid 1).toBaseIO) matches .error _)
  -- waitOutcome: an exit of 130 and an end by SIGINT, one number to waitpid, apart.
  let exited ← waitOutcome (← spawn #["/bin/sh", "-c", "exit 130"])
  let signaled ← waitOutcome (← spawn #["/bin/sh", "-c", "kill -s INT $$"])
  t.check "waitOutcome tells an exit of 130 from an end by SIGINT"
    (exited == .exited 130 && signaled == .signaled 2) s!"{repr exited} {repr signaled}"
  let a ← waitpid (← spawn #["/bin/sh", "-c", "exit 130"])
  let b ← waitpid (← spawn #["/bin/sh", "-c", "kill -s INT $$"])
  t.check "which waitpid gives as one number, 130" (a == 130 && b == 130) s!"{a} {b}"
  let r ← waitOutcome (← spawn #["/bin/sh", "-c", "exit 0"])
  t.check "waitOutcome gives an exit of 0" (r == .exited 0) s!"{repr r}"
  t.check "waitOutcome of no child throws" ((← (waitOutcome 1).toBaseIO) matches .error _)

/-- A PATH entry the kernel gives ELOOP or ENAMETOOLONG for is passed by, as
`execvp` does, directly and through the helper; a name with a `/` keeps that
errno. -/
def spawnPathErrors (t : T) (dir : System.FilePath) : IO Unit := do
  let root := dir / "path-errors"
  let bin := root / "bin"
  IO.FS.createDirAll bin
  IO.FS.writeFile (bin / "lean-posix-echo") "#!/bin/sh\necho ran\n"
  let made ← IO.Process.output { cmd := "/bin/chmod", args := #["+x", (bin / "lean-posix-echo").toString] }
  t.check "the program on PATH is made executable" (made.exitCode == 0) made.stderr
  let loop := root / "loop"
  let linked ← IO.Process.output { cmd := "/bin/ln", args := #["-s", "loop", loop.toString] }
  t.check "a symlink to itself is made" (linked.exitCode == 0) linked.stderr
  let long := (root / String.ofList (List.replicate 300 'a')).toString
  let self := (← IO.appPath).toString
  for record in [false, true] do
    let how := if record then "through the helper" else "directly"
    let args (name : String) : Array String :=
      #[self, "path-name", name] ++ (if record then #[(root / "record").toString] else #[])
    for (what, entry) in [("a symlink loop", loop.toString), ("a component too long", long)] do
      let r ← spawned (args "lean-posix-echo") #[s!"PATH={entry}:{bin}"]
      t.check s!"a PATH entry with {what} is passed by for a later one, {how}" (r == .ok ("ran\n", 0)) s!"{repr r}"
      let r ← spawned (args "lean-posix-echo") #[s!"PATH={entry}"]
      t.check s!"a PATH with only {what} fails with ENOENT, {how}" (r == .ok ("exec 2\n", 0)) s!"{repr r}"
    for (what, name, errno) in
        [("a symlink loop", s!"{loop}/lean-posix-echo", 62), ("a component too long", s!"{long}/lean-posix-echo", 63)] do
      let r ← spawned (args name)
      t.check s!"a name with a / through {what} keeps its errno, {how}" (r == .ok (s!"exec {errno}\n", 0)) s!"{repr r}"

/-- A stream's source of 2^31 or more is refused as one that is not open, before
the working directory is opened (one that cannot be is not what fails). `pipe`
gives ends above 2 with the caller's 0, 1 or 2 closed (`tests pipe-low`). The helper
refuses another protocol version with nothing written, so a full stderr cannot
hold it; the same arguments with its own marker get its greeting. -/
def spawnEdges (t : T) (dir : System.FilePath) : IO Unit := do
  for fd in ([0x80000000, 0xFFFFFFFD] : List UInt32) do
    for (name, act) in [("stdin", trySpawn #["true"] #[] fd (cwd := some (dir / "edge-missing"))),
        ("stdout", trySpawn #["true"] #[] inherit fd (cwd := some (dir / "edge-missing"))),
        ("stderr", trySpawn #["true"] #[] inherit inherit fd (cwd := some (dir / "edge-missing")))] do
      let r ← act
      t.check s!"a {name} of {fd} is refused at dup2 with EBADF before the cwd is opened"
        (r == .error { stage := "dup2", errno := 9 }) s!"{repr r}"
  let self := (← IO.appPath).toString
  for (mode, says) in [("0", "above 2, 0 closed, read mm\n"), ("012", "above 2, 012 closed, read mm\n"),
      ("full", "threw EMFILE, 2 free\n"), ("full-second", "threw EMFILE, 3 free\n")] do
    let r ← spawned #["/bin/sh", "-c", "ulimit -n 64; exec \"$0\" pipe-low \"$1\"", self, mode]
    t.check s!"pipe with low descriptors closed ({mode}) gives ends above 2, or throws and leaves none"
      (r == .ok (says, 0)) s!"{repr r}"
  let helper := ((((← IO.appPath).parent.getD ".")) / cttyHelperName).toString
  for version in [4, 5] do
    let (rr, rw) ← Posix.pipe
    let (gr, gw) ← Posix.pipe
    let (er, ew) ← Posix.pipe
    let pid ← spawn #[helper, s!"--lean-posix-ctty-v{version}", toString rw, toString gr, "0", "0", "0", "0"] #[]
      inherit inherit ew (keep := some #[rw, gr])
    -- The go pipe's write end too: a helper that took the marker would wait on it.
    close rw; close gr; close ew; close gw
    let said ← readAll er
    let reported ← readAll rr
    close er; close rr
    let end_ ← waitOutcome pid
    let seen := s!"{(text said).quote} {(text (reported.extract 0 8)).quote} {reported.size} {repr end_}"
    if version == 4 then
      t.check "the helper refuses another protocol version, with exit status 127 and nothing written"
        (said.size == 0 && reported.size == 0 && end_ == .exited 127) seen
    else
      -- The control: only the marker differs, so it alone is what was refused.
      t.check "the same arguments with the helper's own marker get its greeting"
        (text (reported.extract 0 8) == "lpctty5\n") seen

/-- Adds O_NONBLOCK (4) to `fd`'s file status flags, or takes it off (F_GETFL 3,
F_SETFL 4 on macOS): whether that failed. -/
@[extern c inline "({ extern int fcntl(int, int, ...); int f = fcntl(#1, 3, 0); lean_io_result_mk_ok(lean_box(f < 0 || fcntl(#1, 4, #2 ? f | 4 : f & ~4) != 0)); })"]
opaque setNonblock (fd : UInt32) (on : Bool) : IO Bool

/-- `tests fifo-watch FIFO`: `openEvents` and `watch` of a FIFO without a writer,
a writer whose only reader is `watch`'s descriptor, the events of its write, rename
and deletion, none between them, a writer of `FIFO.events` whose only reader is
`openEvents`' descriptor, and `openEvents` of a device that refuses a change of its
flags. In a process of its own, whose watchdog ends it when an open waits. -/
def fifoWatch (fifo : String) : IO UInt32 := do
  watchdogSection "watching a FIFO without a writer"
  startWatchdog 60 -- delay: test deadline: this child, whose opens wait for ever when they block
  let .ok d ← openEvents fifo | return 2
  IO.println s!"opened, nonblocking {← nonblocking d}"
  let k ← newKq
  let .ok w ← watch k fifo 0 | return 3
  close d
  IO.println s!"watched, nonblocking {← nonblocking w}"
  -- A writer's open waits for a reader, and there is only `w`.
  let writer ← IO.FS.Handle.mk fifo .write
  -- Each step's one event is taken, and nothing is queued before the next.
  let quiet : IO Bool := return (← kqWait k true) == .ok {}
  let step (what : String) (act : IO Unit) : IO Unit := do
    let before ← quiet
    act
    let r ← kqWait k false
    IO.println s!"{what} {before} {r == .ok { changed := #[w] }} {← quiet}"
  step "write" do writer.putStr "x"; writer.flush
  step "rename" (IO.FS.rename fifo (fifo ++ ".moved"))
  step "delete" (IO.FS.removeFile (fifo ++ ".moved"))
  let .ok alone ← openEvents (fifo ++ ".events") | return 4
  watchdogSection "a writer whose only reader is openEvents' descriptor"
  let _second ← IO.FS.Handle.mk (fifo ++ ".events") .write
  IO.println s!"a writer with openEvents' reader alone"
  close alone
  let .ok device ← openEvents "/dev/dtracehelper" | return 5
  let before ← nonblocking device
  -- The change `openEvents` made to take the flag off is one this device refuses.
  IO.println s!"device, nonblocking {before}, change refused {← setNonblock device false}"
  return 0

/-- `openEvents` and `watch` wait for no writer (`tests fifo-watch`). -/
def pathWatches (t : T) (dir : System.FilePath) : IO Unit := do
  let fifo := (dir / "unwritten").toString
  let made ← IO.Process.output { cmd := "/usr/bin/mkfifo", args := #[fifo, fifo ++ ".events"] }
  t.check "two FIFOs to watch are made" (made.exitCode == 0) made.stderr
  let out ← IO.Process.output { cmd := (← IO.appPath).toString, args := #["fifo-watch", fifo] }
  t.check "openEvents and watch do not wait for a FIFO's writer and give blocking descriptors, each the FIFO's reader; a watch sees it written, renamed and deleted"
    (out.exitCode == 0 && out.stdout ==
      "opened, nonblocking 0\nwatched, nonblocking 0\nwrite true true true\nrename true true true\ndelete true true true\na writer with openEvents' reader alone\ndevice, nonblocking 0, change refused true\n")
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

def drains (t : T) : IO Unit := do
  let (r, w) ← Posix.pipe
  t.check "drainNow of an empty pipe with a writer gives nothing, without waiting" ((← drainNow r).size == 0)
  -- Filled until not one byte more goes in without waiting.
  if ← setNonblock w true then t.check "a pipe's write end is made non-blocking" false
  let full ← writeAll w (ByteArray.mk (Array.replicate (1 <<< 20) 120))
  let mut one : UInt32 := 0
  for _ in [0:1 <<< 20] do
    one ← writeAll w (bytes "x")
    if one != 0 then break
  let restored ← setNonblock w false
  -- Its byte goes in only once the drain's read has made room.
  let later ← IO.asTask (prio := .dedicated) (writeAll w (bytes "y"))
  let first ← drainNow r
  -- A drain that made no room would leave the writer waiting: end it with EPIPE.
  if first.isEmpty then close r
  let wrote ← IO.ofExcept later.get
  let second ← if first.isEmpty then pure ByteArray.empty else drainNow r
  unless first.isEmpty do close r
  close w
  t.check "drainNow of a full pipe gives the bytes there, not one written once it made room"
    (!restored && full == 35 && one == 35 && !first.isEmpty && first.data.all (· == 120)
      && wrote == 0 && text second == "y")
    s!"{restored} {full} {one} {first.size} {wrote} {second.size}"
  -- A second reader takes a byte between the drain's look and its read.
  let some bin := (← IO.appPath).parent | t.check "the tests have a directory" false
  let got ← spawned #[(← IO.appPath).toString, "drain-steal"]
    #[s!"DYLD_INSERT_LIBRARIES={bin / "lean-posix-exec-signal.dylib"}", "LEAN_POSIX_TEST_STEAL_READ=200"]
  t.check "drainNow does not read again for a byte another reader took" (got == .ok ("bc\n", 0)) s!"{repr got}"

/-- `setNonblocking`, `readOnce` and `writeOnce` on pipes and a kqueue, each
errno they name that a test can bring about. -/
def onces (t : T) : IO Unit := do
  let said : Except UInt32 ByteArray → String
    | .ok b => s!"ok {(text b).quote}"
    | .error e => s!"errno {e}"
  let (r, w) ← Posix.pipe
  let d ← t.fd "dupPrivate gives a copy of a pipe's read end" (← dupPrivate r)
  let set ← setNonblocking d true
  let after := (← nonblocking r, ← nonblocking d, ← nonblocking w)
  t.check "setNonblocking sets the flag of the open file, which a copy shares and the other end does not"
    (set == .ok () && after == (1, 1, 0)) s!"{repr set} {after}"
  let empty ← readOnce r 8
  t.check "readOnce of an empty non-blocking pipe is EAGAIN" (said empty == "errno 35") (said empty)
  let cleared ← setNonblocking r false
  let after := (← nonblocking r, ← nonblocking d)
  t.check "setNonblocking clears it again" (cleared == .ok () && after == (0, 0)) s!"{repr cleared} {after}"
  close d
  let bad ← setNonblocking 0x7fffffff true
  t.check "setNonblocking of no descriptor is EBADF" (bad == .error 9) s!"{repr bad}"
  let k ← newKq
  let kqueueSaid ← setNonblocking k true
  let flag ← nonblocking k
  t.check "setNonblocking of a kqueue is ENOTTY, with the flag changed for all that"
    (kqueueSaid == .error 25 && flag == 1) s!"{repr kqueueSaid} {flag}"
  close k
  let sent ← writeOnce w (bytes "abcdef") 3
  t.check "writeOnce writes from its offset and says how many" (sent == .ok 3) s!"{repr sent}"
  let a := said (← readOnce r 2)
  let b := said (← readOnce r 8)
  t.check "readOnce gives at most what it was asked, then what is there"
    (a == "ok \"de\"" && b == "ok \"f\"") s!"{a}, {b}"
  let none_ := said (← readOnce r 0)
  t.check "readOnce of no bytes gives none" (none_ == "ok \"\"") none_
  let atEnd ← writeOnce w (bytes "abc") 3
  let past ← writeOnce w (bytes "abc") 4
  let atEndBad ← writeOnce 0x7fffffff (bytes "abc") 3
  let toRead ← writeOnce r (bytes "abc")
  t.check "writeOnce at the end writes no byte, still failing with EBADF; past the end is EINVAL; to a read end EBADF"
    (atEnd == .ok 0 && past == .error 22 && atEndBad == .error 9 && toRead == .error 9)
    s!"{repr atEnd} {repr past} {repr atEndBad} {repr toRead}"
  let huge := said (← readOnce r 0x80000000)
  let hugeBad := said (← readOnce 0x7fffffff 0x80000000)
  let noFd := said (← readOnce 0x7fffffff 1)
  let fromWrite := said (← readOnce w 1)
  t.check "readOnce above 2^31-1 is EINVAL, whatever the descriptor; of none or of a write end EBADF"
    (huge == "errno 22" && hugeBad == "errno 22" && noFd == "errno 9" && fromWrite == "errno 9")
    s!"{huge}, {hugeBad}, {noFd}, {fromWrite}"
  -- More than the pipe holds: one write takes a part, and the next finds no room.
  let all := ByteArray.mk ((Array.range (1 <<< 22)).map fun i => (i % 251).toUInt8)
  discard <| setNonblocking w true
  let first ← writeOnce w all
  let mut gone := 0
  let mut last : Except UInt32 USize := first
  for _ in [0:1024] do
    match last with
    | .ok n =>
      gone := gone + n.toNat
      last ← writeOnce w all gone.toUSize
    | .error _ => break
  t.check "writeOnce to a non-blocking pipe takes a part of what does not fit, and EAGAIN once it is full"
    ((match first with | .ok n => 0 < n.toNat && n.toNat < all.size | .error _ => false) && last == .error 35)
    s!"{repr first} {gone} {repr last}"
  discard <| setNonblocking r true
  let mut got := ByteArray.empty
  let mut stop : Except UInt32 ByteArray := .ok got
  for _ in [0:1024] do
    stop ← readOnce r 65536
    match stop with
    | .ok b =>
      if b.isEmpty then break
      got := got ++ b
    | .error _ => break
  t.check "the pipe holds exactly the bytes writeOnce said it took"
    (got.size == gone && got.data == (all.extract 0 gone).data && said stop == "errno 35")
    s!"{got.size} {gone} {said stop}"
  close w
  let ended := said (← readOnce r 8)
  t.check "readOnce of a pipe whose writer closed gives no bytes" (ended == "ok \"\"") ended
  close r
  let (r, w) ← Posix.pipe
  close r
  let ignored ← disposition 13
  -- Not written with SIGPIPE as it is by default, which would end the run.
  let broken ← if ignored == "ign" then writeOnce w (bytes "a") else pure (.ok 0)
  t.check "writeOnce to a pipe with no reader is EPIPE, SIGPIPE ignored"
    (ignored == "ign" && broken == .error 32) s!"{ignored} {repr broken}"
  close w

/-- `openNonblocking` and `ttyName` on a pty. -/
def terminalPaths (t : T) (dir : System.FilePath) : IO Unit := do
  let (m, s) ← t.pty
  let name ← ttyName s
  let path := match name with | .ok p => p | .error _ => ""
  t.check "ttyName of a pty's slave is its device" (path.startsWith "/dev/ttys") s!"{repr name}"
  let (pr, pw) ← Posix.pipe
  let null ← t.fd "openNonblocking opens /dev/null" (← openNonblocking "/dev/null")
  let errs := [← ttyName m, ← ttyName pr, ← ttyName null, ← ttyName 0x7fffffff]
  t.check "ttyName of a master is ERANGE, of a pipe and /dev/null ENOTTY, of no descriptor EBADF"
    (errs == [.error 34, .error 25, .error 25, .error 9]) s!"{repr errs}"
  close null; close pr; close pw
  let fd ← t.fd "openNonblocking opens the slave by its name" (← openNonblocking path)
  let flag ← nonblocking fd
  let again ← ttyName fd
  let empty ← readOnce fd 8
  t.check "the descriptor is the terminal's, non-blocking: a read with nothing there is EAGAIN"
    (flag == 1 && again == name && (match empty with | .error e => e == 35 | .ok _ => false))
    s!"{flag} {repr again}"
  -- One byte, so that no read can give only a part of it.
  let sent ← writeOnce fd (bytes "h")
  let back ← if sent == .ok 1 then readOnce m 8 else pure (.error 0)
  t.check "it writes to the terminal: the master reads it"
    (sent == .ok 1 && (match back with | .ok b => text b == "h" | .error _ => false)) s!"{repr sent}"
  -- A copy without close-on-exec shows that the child reports what it inherits.
  let plain ← t.fd "dupPrivate gives a copy of the opened terminal" (← dupPrivate fd)
  let free ← lowestFree
  let copied ← dup2 plain free
  let inChild ← childFds (free.toNat + 1)
  t.check "no child inherits openNonblocking's descriptor, while one without close-on-exec is inherited"
    (copied == .ok () && !inChild.contains fd.toNat && inChild.contains free.toNat) s!"{fd} {free} {inChild}"
  close free; close plain; close fd; close s
  let closed ← readOnce m 8
  t.check "readOnce of a pty's master whose slave is closed gives no bytes"
    (match closed with | .ok b => b.isEmpty | .error _ => false)
    (match closed with | .ok b => s!"ok {(text b).quote}" | .error e => s!"errno {e}")
  close m
  let made := dir / "once.made"
  let free ← lowestFree
  let errs := [← openNonblocking made.toString, ← openNonblocking dir.toString,
    ← openNonblocking "/dev/null\x00tail"]
  t.check "openNonblocking says ENOENT, making nothing, EISDIR, and EINVAL for a NUL byte, nothing left open"
    (errs == [.error 2, .error 21, .error 22] && !(← made.pathExists) && (← lowestFree) == free) s!"{repr errs}"

/-- Waits until the child `pid` has stopped, taking no report of it: 0, or the
errno; EINVAL when it ended instead. -/
@[extern "lean_posix_test_wait_stopped"]
opaque waitStopped (pid : UInt32) : IO UInt32

/-- Has this process traced by its parent (PT_TRACE_ME) and stops it with
SIGSTOP: 0 once continued, or the errno. -/
@[extern "lean_posix_test_trace_stop"]
opaque traceStop : IO UInt32

/-- A child, `cat` of a pipe whose write end is this process's descriptor 202
only: it runs until that is closed. -/
def catUntil202 : IO UInt32 := do
  let (r, w) ← Posix.pipe
  unless (← dup2 w 202) == .ok () do throw (IO.userError "dup2 202")
  close w
  let pid ← spawn #["/bin/cat"] #[] r (keep := some #[])
  close r
  return pid

/-- `tests once-hooks`, run with `Tests/exec_signal.c`'s hooks inserted, which
interrupt the calls and end a child only once its end is waited for. -/
def onceHooks : IO Unit := do
  let say (s : String) : IO Unit := do
    IO.println s
    (← IO.getStdout).flush
  let (r, w) ← Posix.pipe
  unless (← dup2 r 200) == .ok () && (← dup2 w 201) == .ok () do throw (IO.userError "dup2")
  say s!"write {repr (← writeOnce 201 (bytes "abc"))}"
  say s!"read {match ← readOnce 200 8 with | .ok b => text b | .error e => s!"errno {e}"}"
  close 200; close 201; close r; close w
  -- A child that runs, one stopped with the stop not taken, and one with SIGCHLD
  -- ignored, which nothing is left to reap. A wait that did not wait leaves a child
  -- the SIGKILL after it ends, which its outcome then shows.
  for stopped in [false, true] do
    let pid ← if stopped then spawn #["/bin/sh", "-c", "kill -s STOP $$; exit 3"] else catUntil202
    if stopped then say s!"stopped {← waitStopped pid}"
    let free ← lowestFree
    let waited ← waitUnreaped pid
    let closed := (← lowestFree) == free
    discard <| kill pid.toInt32 9
    let again ← waitUnreaped pid
    say s!"waited {repr waited} {closed} {repr again} {repr (← waitOutcome pid)} {repr (← waitUnreaped pid)}"
  if ← ignoreSignal 20 then throw (IO.userError "SIGCHLD")
  -- Another child runs throughout: the kernel wakes a blocked `waitid` of such a
  -- process only once no child is left.
  let (r, w) ← Posix.pipe
  discard <| spawn #["/bin/cat"] #[] r (keep := some #[])
  close r
  let pid ← catUntil202
  let free ← lowestFree
  let waited ← waitUnreaped pid
  say s!"ignored {repr waited} {(← lowestFree) == free}"
  close w

/-- `tests once-gone`, run with the hook that lets a child end only once its exit
is to be watched, and waits for that end before the watch. -/
def onceGone : IO Unit := do
  let pid ← catUntil202
  let free ← lowestFree
  let waited ← waitUnreaped pid
  let same := (← lowestFree) == free
  IO.println s!"{repr waited} {same} {repr (← waitOutcome pid)}"
  -- Again with SIGCHLD ignored: the kernel reaps the child itself.
  if ← ignoreSignal 20 then throw (IO.userError "SIGCHLD")
  let pid ← catUntil202
  let free ← lowestFree
  let waited ← waitUnreaped pid
  IO.println s!"{repr waited} {(← lowestFree) == free}"

/-- `tests once-inherited`, executed with SIGCHLD's ignore inherited. -/
def onceInherited : IO Unit := do
  let ignored ← disposition 20
  let pid ← spawn #["/bin/sh", "-c", "exit 3"]
  let waited ← waitUnreaped pid
  IO.println s!"{ignored} {repr waited} {repr (← waitOutcome pid)}"

/-- `tests once-emfile`, under a limit of 64 descriptors, every one taken. -/
def onceEmfile : IO UInt32 := do
  let (r, w) ← Posix.pipe
  let pid ← spawn #["/bin/cat"] #[] r (keep := some #[])
  close r
  -- At most 100 dups, under the limit of 64.
  for _ in [0:100] do
    let .ok _ ← dupPrivate 0 | break
  let opened ← openNonblocking "/dev/null"
  let waited ← waitUnreaped pid
  close w
  IO.println s!"{repr opened} {repr waited} {repr (← waitOutcome pid)}"
  return 0

/-- `tests unreaped-refused`, run with the watch of a process refused. -/
def unreapedRefused : IO Unit := do
  let pid ← catUntil202
  let free ← lowestFree
  let r ← waitUnreaped pid
  let same := (← lowestFree) == free
  close 202
  IO.println s!"{repr r} {same} {repr (← waitOutcome pid)}"

/-- `tests traced-stop`: a child its parent traces, which stops itself, and exits
with 23 once continued. -/
def tracedStop : IO UInt32 := do
  if (← traceStop) != 0 then return 9
  return 23

/-- `tests traced-wait`, run with the hook that continues a traced child whose stop
a `waitpid` was given. -/
def tracedWait : IO Unit := do
  let pid ← spawn #[(← IO.appPath).toString, "traced-stop"]
  let code ← waitpid pid
  let again ← try some <$> waitOutcome pid catch _ => pure none
  -- The errno, 10 (ECHILD) once nothing is left to wait for.
  let left ← waitUnreaped pid
  IO.println s!"{code} {repr again} {repr left}"

/-- `waitpid` of a traced child that stops: it waits on for the exit. -/
def traced (t : T) : IO Unit := do
  let lib := ((← IO.appPath).parent.getD ".") / "lean-posix-exec-signal.dylib"
  let out ← IO.Process.output
    { cmd := (← IO.appPath).toString, args := #["traced-wait"],
      env := #[("DYLD_INSERT_LIBRARIES", some lib.toString), ("LEAN_POSIX_TEST_CONTINUE_TRACED", some "1")] }
  t.check "waitpid goes on past a traced child's stop and gives its exit status"
    (out.exitCode == 0 && out.stdout.startsWith "23 " && out.stderr == "probe: wait given a stop, continued\n")
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  -- What `waitOutcome`'s doc comment says of macOS.
  let want := s!"23 {repr (some (ExitOutcome.exited 23))} {repr (Except.error 10 : Except UInt32 Unit)}\n"
  t.check "macOS gives a traced child's exit to a second wait too, which reaps it"
    (out.exitCode == 0 && out.stdout == want) s!"{out.exitCode} {out.stdout.quote}"

/-- `waitUnreaped`: a child's end waited for and left unreaped. -/
def unreaped (t : T) : IO Unit := do
  for (script, outcome) in [("exit 7", ExitOutcome.exited 7), ("kill -s KILL $$", .signaled 9)] do
    let pid ← spawn #["/bin/sh", "-c", script]
    let first ← waitUnreaped pid
    let second ← waitUnreaped pid
    let o ← waitOutcome pid
    let third ← waitUnreaped pid
    t.check s!"waitUnreaped waits for a child's {script}, leaves it for another wait and waitOutcome, then ECHILD"
      (first == .ok () && second == .ok () && o == outcome && third == .error 10)
      s!"{repr first} {repr second} {repr o} {repr third}"
  let errs := [← waitUnreaped 0, ← waitUnreaped 0x80000000, ← waitUnreaped 0xffffffff,
    ← waitUnreaped (← IO.Process.getPID)]
  t.check "waitUnreaped refuses pid 0 and above 2^31-1 with EINVAL, and says ECHILD of no child"
    (errs == [.error 22, .error 22, .error 22, .error 10]) s!"{repr errs}"
  let self := (← IO.appPath).toString
  let lib := ((← IO.appPath).parent.getD ".") / "lean-posix-exec-signal.dylib"
  let out ← IO.Process.output
    { cmd := self, args := #["once-hooks"],
      env := #[("DYLD_INSERT_LIBRARIES", some lib.toString), ("LEAN_POSIX_TEST_EINTR", some "1"),
        ("LEAN_POSIX_TEST_AT_EXIT_WAIT", some "1")] }
  let waitedFor (code : Nat) :=
    s!"waited {repr (Except.ok () : Except UInt32 Unit)} true {repr (Except.ok () : Except UInt32 Unit)} \
      {repr (ExitOutcome.exited code.toUInt8)} {repr (Except.error 10 : Except UInt32 Unit)}\n"
  let stdout := s!"write {repr (Except.ok 3 : Except UInt32 USize)}\nread abc\n" ++ waitedFor 0 ++ "stopped 0\n" ++
    waitedFor 3 ++ s!"ignored {repr (Except.error 10 : Except UInt32 Unit)} true\n"
  let interrupted (call : String) := s!"probe: {call} interrupted\nprobe: {call} interrupted\n"
  let stderr := interrupted "write" ++ interrupted "read" ++ interrupted "waitid" ++ interrupted "exit wait" ++
    "probe: exit wait, running\nprobe: exit wait, stopped\nprobe: exit wait, running\n"
  t.check "readOnce, writeOnce and waitUnreaped go on past EINTR; waitUnreaped waits for a running child, past a stop it leaves untaken, and says ECHILD once an unreapable child ends"
    (out.exitCode == 0 && out.stdout == stdout && out.stderr == stderr)
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  let out ← IO.Process.output
    { cmd := self, args := #["once-gone"],
      env := #[("DYLD_INSERT_LIBRARIES", some lib.toString), ("LEAN_POSIX_TEST_AT_EXIT_WATCH", some "1")] }
  let stdout := s!"{repr (Except.ok () : Except UInt32 Unit)} true {repr (ExitOutcome.exited 0)}\n\
    {repr (Except.error 10 : Except UInt32 Unit)} true\n"
  let stderr := "probe: exit watch, ESRCH\nprobe: exit watch, ESRCH\n"
  t.check "waitUnreaped of a child that ends before its exit can be watched, and ECHILD of one the kernel reaps then"
    (out.exitCode == 0 && out.stdout == stdout && out.stderr == stderr)
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  let out ← IO.Process.output { cmd := self, args := #["once-ignore-exec"] }
  let stdout := s!"ign {repr (Except.ok () : Except UInt32 Unit)} {repr (ExitOutcome.exited 3)}\n"
  t.check "with SIGCHLD's ignore only inherited across exec, waitUnreaped leaves the child to be waited for"
    (out.exitCode == 0 && out.stdout == stdout) s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  let out ← IO.Process.output { cmd := "/bin/sh", args := #["-c", "ulimit -S -n 64 && exec \"$0\" once-emfile", self] }
  let stdout := s!"{repr (Except.error 24 : Except UInt32 UInt32)} {repr (Except.error 24 : Except UInt32 Unit)} \
    {repr (ExitOutcome.exited 0)}\n"
  t.check "with no descriptor left, openNonblocking and waitUnreaped of a running child give EMFILE"
    (out.exitCode == 0 && out.stdout == stdout) s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  let out ← IO.Process.output
    { cmd := self, args := #["unreaped-refused"],
      env := #[("DYLD_INSERT_LIBRARIES", some lib.toString), ("LEAN_POSIX_TEST_REFUSE_WATCH", some "proc")] }
  let stdout := s!"{repr (Except.error 12 : Except UInt32 Unit)} true {repr (ExitOutcome.exited 0)}\n"
  t.check "a watch waitUnreaped cannot make is its errno, no descriptor left open, the child still there"
    (out.exitCode == 0 && out.stdout == stdout) s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

/-- `kill` with any signal, and `catchSignals` in a child of its own (`tests
signals`), so this process keeps its own dispositions. -/
def signals (t : T) : IO Unit := do
  for sig in [(15 : UInt8), 1] do
    let pid ← spawn #["sleep", "100"]
    let sent ← kill pid.toInt32 sig.toUInt32
    let r ← waitOutcome pid
    t.check s!"kill {sig} ends a child with that signal" (sent == 0 && r == .signaled sig) s!"{sent} {repr r}"
    t.check s!"kill of the reaped child is ESRCH" ((← kill pid.toInt32 sig.toUInt32) == 3)
  t.check "kill 0 to this process checks it" ((← kill (← IO.Process.getPID).toInt32 0) == 0)
  t.check "kill of no such signal is EINVAL" ((← kill (← IO.Process.getPID).toInt32 99) == 22)
  let out ← IO.Process.output { cmd := (← IO.appPath).toString, args := #["signals"] }
  t.check "catchSignals reports SIGTERM and SIGHUP sent to the process, in either order, which lives on; a child spawned after it dies of SIGINT"
    (out.exitCode == 0 && (out.stdout == "15 1 2\n" || out.stdout == "1 15 2\n"))
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  let none_ ← nextSignal 0x7fffffff
  t.check "nextSignal of no descriptor is EBADF" (none_ == .error 9) s!"{repr none_}"
  -- A kqueue that holds a pipe's end, no signal's watch, whose event is its end.
  let (r, w) ← Posix.pipe
  let watch ← watched (← IO.Process.getPID) r
  close w
  let other ← nextSignal watch.kq
  t.check "nextSignal of an event that is no signal's is EINVAL" (other == .error 22) s!"{repr other}"
  close watch.kq; close r
  let out ← IO.Process.output { cmd := (← IO.appPath).toString, args := #["sigchld-wait"] }
  t.check "with SIGCHLD caught by catchSignals, Lean's Child.wait returns for a child started before and one after, and the signal arrives"
    (out.exitCode == 0 && out.stdout == s!"3 4 {repr (Except.ok 20 : Except UInt32 UInt32)}\n")
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

/-- `tests wait-eintr FILE`, run with the hook that fails the first two calls of
each kind below with EINTR: what each binding gave once it had asked again. The
file's event is there before each wait for it. -/
def waitEintr (file : String) : IO Unit := do
  let (r, w) ← Posix.pipe
  unless (← dup2 r 203) == .ok () do throw (IO.userError "dup2")
  discard <| writeAll w (bytes "abc")
  IO.println s!"read {text (← read 203 8)}"
  IO.FS.writeFile file ""
  let locked ← lockFile file true
  IO.println s!"lockFile {match locked with | .ok _ => "taken" | .error e => s!"errno {e}"}"
  let pid ← spawn #["/bin/sh", "-c", "exit 3"]
  IO.println s!"waitOutcome {repr (← waitOutcome pid)}"
  let record ← IO.FS.Handle.mk (file ++ ".record") .write
  let helped ← trySpawn #["/usr/bin/true"] (record := some (← handleFd record))
  record.flush -- the handle, and so its descriptor, is open until here
  IO.println s!"record spawn {match helped with | .ok _ => "ran" | .error e => toString (repr e)}"
  let k ← newKq
  let .ok d ← watch k file 0 | throw (IO.userError "watch")
  let said (got : Except UInt32 KqEvents) : String :=
    if got == .ok { changed := #[d] } then "changed" else toString (repr got)
  IO.FS.writeFile file "a"
  IO.println s!"kqWait {said (← kqWait k false)}"
  IO.FS.writeFile file "b"
  let timed ← kqWaitFor k 60000 -- delay: test deadline: this wait, whose event is there before it
  IO.println s!"kqWaitFor {said timed}"

/-- `read`, a blocking `lockFile`, `waitOutcome`, a `record` spawn's watch and
wait for the exec, `kqWait` and `kqWaitFor` past EINTR. -/
def interruptedWaits (t : T) (dir : System.FilePath) : IO Unit := do
  let lib := ((← IO.appPath).parent.getD ".") / "lean-posix-exec-signal.dylib"
  let out ← IO.Process.output
    { cmd := (← IO.appPath).toString, args := #["wait-eintr", (dir / "waited").toString],
      env := #[("DYLD_INSERT_LIBRARIES", some lib.toString), ("LEAN_POSIX_TEST_EINTR_WAITS", some "1")] }
  let stdout := s!"read abc\nlockFile taken\nwaitOutcome {repr (ExitOutcome.exited 3)}\n\
    record spawn ran\nkqWait changed\nkqWaitFor changed\n"
  let stderr := String.join <| ["read", "flock", "waitpid", "exec watch", "exec wait", "endless wait", "timed wait"].map fun call =>
    s!"probe: {call} interrupted\nprobe: {call} interrupted\n"
  t.check "read, a blocking lockFile, waitOutcome, a record spawn's waits, kqWait and kqWaitFor go on past EINTR"
    (out.exitCode == 0 && out.stdout == stdout && out.stderr == stderr)
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

/-- `acc` and what the non-blocking `fd` holds now, read until it gives nothing. -/
partial def readHeld (fd : UInt32) (acc : ByteArray) : IO ByteArray := do
  let b ← read fd 4096
  if b.isEmpty then return acc else readHeld fd (acc ++ b)

/-- `acc` and what comes on `master` until the exit `kq` (from `watchSession`)
watches: read as it comes, as a child whose output nobody reads does not end. -/
partial def readUntilExit (kq master : UInt32) (acc : ByteArray) : IO ByteArray := do
  let e ← event kq
  let acc ← readHeld master acc
  if e == 2 then return acc else readUntilExit kq master acc

/-- The output on the pty's master of `tests ARG` run with the slave as its stdio,
and how that process ended; with no pty, its errno and exit 255, which every
caller's check refuses. -/
def onPty (arg : String) : IO (String × ExitOutcome) := do
  let (m, s) ← match ← openPty with
    | .ok p => pure p
    | .error e => return (s!"openPty errno {e}", .exited 255)
  let self := (← IO.appPath).toString
  let pid ← spawn #[self, arg] (stdin := s) (stdout := s)
  -- `watchSession` makes the master non-blocking, so no read of it waits: with
  -- the slave open, one of a master holding nothing would wait for ever. Not
  -- `drainNow`: FIONREAD on a pty's master says 0 on macOS. The slave stays open
  -- until all is read: its last close drops what the master holds.
  let w ← watched pid m
  let out ← if w.exited then readHeld m .empty else readUntilExit w.kq m .empty
  close w.kq
  let code ← waitOutcome pid
  close s
  close m
  return (text out, code)

/-- What `tests flood` writes: over a megabit, each place telling where it is. -/
def flooded : String := " ".intercalate ((List.range 40000).map toString)

def term (t : T) : IO Unit := do
  t.check "termCtl .takeHanded with nothing handed over fails" ((← termCtl .takeHanded) == 1)
  t.check "termCtl .handOver outside the full screen fails" ((← termCtl .handOver) == 1)
  discard <| termCtl .dropHanded
  t.check "termCtl (.reenter .buttons) outside the full screen fails" ((← termCtl (.reenter .buttons)) == 1)
  let out ← IO.Process.output { cmd := (← IO.appPath).toString, args := #["term-read-no-tty"] } (some "x")
  t.check "termRead of a stdin that is no terminal is ENOTTY, and of 0 bytes reads nothing"
    (out.exitCode == 0 && out.stdout == "failed 25 nothing\n") s!"{out.exitCode} {out.stdout.quote}"
  -- The last two ask for more than macOS reads at once.
  for n in [(16 : USize), 0x80000000, 0 - 1] do
    let (m, s) ← t.pty
    -- Its report comes on a pipe, whose end a child that dies early gives.
    let (r, w) ← Posix.pipe
    let pid ← spawn #[(← IO.appPath).toString, "term-read-other", toString n] (stdin := s) (stdout := w)
    close w
    let ready := text (← read r 4096)
    discard <| writeAll m "z".toUTF8
    let code ← waitOutcome pid
    let got := text (← read r 4096)
    close r
    close s
    close m
    t.check s!"termRead of {n} bytes of a terminal that is not the controlling one reads what is there and never waits"
      (ready == "ready" && code == .exited 0 && got == "nothing, read z, nothing.") s!"{ready} {repr code} {got.quote}"
  -- The two ends of a terminal's input: in canonical mode the end-of-file
  -- character (4) on an empty line, and the close of the pty's other side, a hang up.
  for (what, hangUp) in [("the end-of-file character on an empty line", false), ("a hang up", true)] do
    let (m, s) ← t.pty
    unless hangUp do
      let set ← waitOutcome (← spawn #["/bin/stty", "icanon"] (stdin := s))
      t.check "stty makes the pty canonical" (set == .exited 0) s!"{repr set}"
    let (r, w) ← Posix.pipe
    let pid ← spawn #[(← IO.appPath).toString, "term-read-other", "16"] (stdin := s) (stdout := w)
    close w
    let ready := text (← read r 4096)
    if hangUp then close m else discard <| writeAll m (ByteArray.mk #[4])
    let code ← waitOutcome pid
    let got := text (← read r 4096)
    close r
    close s
    unless hangUp do close m
    t.check s!"termRead is ended at {what}"
      (ready == "ready" && code == .exited 0 && got == s!"nothing, ended, {if hangUp then "ended" else "nothing"}.") s!"{ready} {repr code} {got.quote}"
  -- A pipe kept open as stdin, so that no input comes beside the signal.
  let (r, w) ← Posix.pipe
  let code ← waitOutcome (← spawn #[(← IO.appPath).toString, "continued"] (stdin := r))
  close r
  close w
  t.check "kqSetup reports SIGCONT as continued and nothing else" (code == .exited 0) s!"{repr code}"
  let silent ← onPty "silent"
  t.check "onPty of a child that wrote nothing returns, with nothing" (silent.1 == "" && silent.2 == .exited 0)
    s!"{silent.1.quote} {repr silent.2}"
  let flood ← onPty "flood"
  t.check "onPty reads a child that writes more than a pty holds, all of it, in order"
    (flood.1 == flooded && flood.2 == .exited 0) s!"{flood.1.length} of {flooded.length} {repr flood.2}"
  -- `winSize` where stdout says no size; a size set is `tests winch`'s (`pty`).
  let piped ← spawned #[(← IO.appPath).toString, "win-size"]
  t.check "winSize with stdout a pipe is 24 by 80" (piped == .ok ("24 80\n", 0)) s!"{repr piped}"
  let (out, code) ← onPty "win-size"
  t.check "winSize with stdout a pty of no size set is 24 by 80" (out == "24 80\n" && code == .exited 0)
    s!"{out.quote} {repr code}"
  let enter := "\x1b[?1049h"
  let leave := "\x1b[?1049l"
  let (out, code) ← onPty "term"
  t.check "termCtl (.enter .buttons) enters the full screen and .leave leaves it"
    (code == .exited 0 && contains out s!"{enter}" && contains out "inside" && contains out leave) s!"{repr code} {out.quote}"
  let mouseOn := "\x1b[?1000h"
  let sgrOn := "\x1b[?1006h"
  t.check "termCtl (.enter .buttons) turns SGR mouse reports on" (contains out mouseOn && contains out sgrOn) out.quote
  let motionOn := "\x1b[?1003h"
  let motionOff := "\x1b[?1003l"
  let pointerReset := "\x1b]22;\x1b\\"
  -- The whole leave string, in its order: the pointer reset before the alternate
  -- screen is left, as each screen has a shape stack of its own.
  let cancel := "\x18\x1b\\\x1b[?2026l"
  let leaveAll := s!"{cancel}\x1b[?1006l{motionOff}\x1b[?1000l{pointerReset}\x1b[0m\x1b[?7h\x1b[?25h{leave}"
  t.check "termCtl (.enter .buttons) does not turn any-motion reports on, and leaving resets them and the pointer"
    (!contains out motionOn && contains out leaveAll) out.quote
  let (out, code) ← onPty "term-hand-over"
  t.check "termCtl .handOver leaves the environment, and so a child's, without the hand-over, .dropHanded drops it, a failed execResume without successorTakes keeps it, and .takeHanded refuses it in a screen entered here, keeping it for after .leave"
    (code == .exited 0 && contains out s!"handed 0 env true true dropped 1 exec 2 entered 1 took 0 true.{leaveAll}")
    s!"{repr code} {out.quote}"
  let (out, code) ← onPty "term-motion"
  t.check "termEnter (motion := true) turns SGR any-motion reports on"
    (code == .exited 0 && contains out enter && contains out motionOn && contains out sgrOn && !contains out mouseOn
      && contains out "inside") s!"{repr code} {out.quote}"
  t.check "and leaving turns them off and resets the pointer shape before leaving the alternate screen"
    (contains out leaveAll) s!"{repr code} {out.quote}"
  let (out, code) ← onPty "term-motion-no-mouse"
  t.check "termEnter (mouse := false) (motion := true) still turns any-motion reports on"
    (code == .exited 0 && contains out motionOn && contains out sgrOn && contains out leaveAll) s!"{repr code} {out.quote}"
  let (out, code) ← onPty "term-no-mouse"
  t.check "termEnter (mouse := false) enters the full screen without mouse reports"
    (code == .exited 0 && contains out enter && contains out "inside" && contains out leave
      && !contains out mouseOn && !contains out sgrOn) s!"{repr code} {out.quote}"
  let (out, code) ← onPty "term-signal"
  t.check "a signal leaves the full screen and ends the process by that signal"
    (code == .signaled 15 && contains out enter && contains out leave && !contains out "survived") s!"{repr code} {out.quote}"
  let (out, code) ← onPty "term-motion-signal"
  t.check "a signal leaves any-motion reports off and the pointer shape reset"
    (code == .signaled 15 && contains out motionOn && contains out leaveAll && !contains out "survived") s!"{repr code} {out.quote}"
  -- In a child, as `.installHandlers` changes this process's signals. The child starts from
  -- SIGTSTP (18) at its default through `defaultSignals`, and SIGCONT (19) as it
  -- inherited it: `.installHandlers` ignores SIGTSTP, catches SIGTERM (15) and leaves SIGCONT
  -- as it was; then `defaultSignals` puts SIGTSTP back, as an ignored signal
  -- survives exec into a command.
  let out ← IO.Process.output { cmd := (← IO.appPath).toString, args := #["term-dispositions"] }
  let ok := match out.stdout.splitOn "\n" with
    | [before, l1001, lDefault, ""] =>
      let c := before.drop "before 18 dfl 19 ".length |>.toString
      before == s!"before 18 dfl 19 {c}"
        && l1001 == s!"1001 18 ign 19 {c} 15 caught" && lDefault == s!"defaultSignals 18 dfl 19 {c}"
    | _ => false
  t.check "termCtl .installHandlers ignores SIGTSTP, leaves SIGCONT alone, and defaultSignals puts SIGTSTP back"
    (out.exitCode == 0 && ok) s!"{out.exitCode} {out.stdout.quote}"
  -- The shell ignores SIGHUP (1), SIGINT (2) and SIGQUIT (3) before it becomes the
  -- child, as `nohup` and `&` do; Lean's start ignores SIGPIPE (13) there.
  let out ← IO.Process.output
    { cmd := "/bin/sh", args := #["-c", "trap '' HUP INT QUIT; exec \"$0\" term-ignored", (← IO.appPath).toString] }
  t.check "termCtl .installHandlers keeps an ignored signal ignored, so writeAll to a pipe with no reader gives EPIPE and a child spawned after ignores SIGHUP, SIGINT and SIGQUIT too, while SIGPIPE put back to its default gets the handler"
    (out.exitCode == 0 && out.stdout == "32 1 ign 2 ign 3 ign 13 ign 15 caught\nsurvived\n13 caught\n")
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"
  let out ← IO.Process.output { cmd := (← IO.appPath).toString, args := #["term-blocked"] }
  t.check "termCtl .installHandlers changes no signal mask: the signals the program blocked stay blocked, the others unblocked"
    (out.exitCode == 0 && out.stdout == "blocked true, same true, usr1 caught, term caught\n")
    s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

def sayRead : TermRead → String
  | .bytes b => s!"read {text b}"
  | .nothing => "nothing"
  | .ended => "ended"
  | .failed e => s!"failed {e}"

/-- A full-screen program's loop, as the job `Tests/term_job.c` runs on its
controlling terminal, reporting each step as a line on stderr, so that only
`termCtl` writes to the terminal. With `peek` it reads before it takes the
terminal back. `q` ends it. -/
partial def termJob (peek : Bool) : IO UInt32 := do
  let say (line : String) : IO Unit := do
    let err ← IO.getStderr
    err.putStr (line ++ "\n")
    err.flush
  let read : IO String := sayRead <$> termRead 16
  discard <| termCtl .installHandlers
  if (← termEnter) != 0 then return 3
  let kq ← newKq
  setupKq kq
  say "ready"
  -- Reads until nothing is left, at most `n` times: whether `q` came.
  let rec readAll : Nat → IO Bool
    | 0 => return false
    | n + 1 => do
      let got ← read
      say got
      if got == "read q" then return true
      if got.startsWith "read " then readAll n else return false
  let rec loop : IO UInt32 := do
    let .ok ev ← kqWait kq false | return 4
    if ev.continued then
      if peek then say s!"before {← read}"
      let r ← termCtl (.reenter .buttons)
      say s!"reentered {r}"
      -- SIGTTOU (22) as the job started with it, after `reenter` changed both.
      if r == 0 && (← disposition 22) == "ign" then
        say s!"ttou ignored, {if (← blocked 22) then "blocked" else "unblocked"}"
      if r != 0 then
        discard <| termCtl .leave
        say "end"
        return 0
    -- What was typed while the terminal was cooked raises no event of its own.
    if ev.input || ev.continued then
      if ← readAll 100 then
        discard <| termCtl .leave
        return 0
    loop
  loop

@[extern c inline "({ extern int setenv(const char*, const char*, int); lean_io_result_mk_ok(lean_box(setenv(lean_string_cstr(#1), lean_string_cstr(#2), 1) != 0)); })"]
opaque setEnv (name value : @& String) : IO Bool

/-- Whether this is the process's first thread. -/
@[extern c inline "({ extern int pthread_main_np(void); lean_io_result_mk_ok(lean_box(pthread_main_np() != 0)); })"]
opaque onFirstThread : IO Bool

/-- A line of a job's report, on its stderr. -/
def report (line : String) : IO Unit := do
  let err ← IO.getStderr
  err.putStr (line ++ "\n")
  err.flush

def handedGone : IO Bool := return (← IO.getEnv "LEAN_POSIX_TERMIOS").isNone

/-- The environment a child spawned now gets, as env(1) prints it; none when it
did not run. -/
def childEnv : IO (Option String) := do
  return match ← spawned #["/usr/bin/env"] with
    | .ok (out, 0) => some out
    | _ => none

/-- A child that reports the signals blocked in the mask it started with. -/
def reportChildMask : IO Unit := do
  discard <| waitpid (← spawn #[(← IO.appPath).toString, "mask"])

/-- Recurses until the stack is gone: the write after the call keeps its frame. -/
partial def overflow (r : IO.Ref Nat) (n : Nat) : IO Unit := do
  r.set n
  overflow r (n + 1)
  r.set n

/-- Whether a write to a pipe with no reader raised SIGPIPE (13), as EPIPE says. -/
def brokenWrite : IO Bool := do
  let (r, w) ← Posix.pipe
  close r
  let e ← writeAll w (bytes "x")
  close w
  return e == 32

/-- The jobs of the hand-over and stack scenarios; each ends by itself or by the
harness's signal. -/
def handJob (mode : String) : IO UInt32 := do
  match mode with
  | "exec-mask" =>
    if (← termEnter) != 0 then return 3
    if (← termCtl .handOver) != 0 then return 4
    let e ← execResume "/nonexistent/lean-posix" true
    report s!"exec {e}, usr1 {← blocked 30}, term {← blocked 15}"
    reportChildMask
    discard <| termCtl .leave
    -- Left, so a hand-over still held would be taken.
    report s!"took {← termCtl .takeHanded}"
    return 0
  | "enter-refused" =>
    -- The change to raw mode fails with EACCES (13, not the 1 `enter` gives;
    -- `Tests/exec_signal.c`), before the screen is entered and again once it is.
    if ← setEnv "LEAN_POSIX_TEST_REFUSE_RAW" "13" then return 2
    let first ← termEnter
    report s!"first {first}, held {← termCtl .handOver}"
    if (← termEnter) != 0 then return 3
    if ← setEnv "LEAN_POSIX_TEST_REFUSE_RAW" "13" then return 2
    let again ← termEnter (motion := true)
    report s!"again {again}, held {← termCtl .handOver}"
    discard <| termCtl .dropHanded
    discard <| termCtl .leave
    return 0
  | "two-threads" =>
    -- `enter` on a thread of its own is held after its change of mode
    -- (`Tests/exec_signal.c`, which says so on descriptor 201 once 200 is open)
    -- until this thread's `leave` waits for the mutex, or gets in beside it.
    let (r, w) ← Posix.pipe
    unless (← dup2 w 201) == .ok () && (← dup2 w 200) == .ok () do return 2
    let first ← IO.asTask (prio := .dedicated) (termCtl (.enter .buttons))
    unless (← linesOf r 1) == "held\n" do return 3
    let left ← termCtl .leave
    report s!"entered {← IO.ofExcept first.get}, left {left}"
    return 0
  | "short-writes" =>
    -- Entered, entered again with other mouse reports, and taken again twice
    -- (`Tests/exec_signal.c` shortens and interrupts each write, and fails the
    -- second `reenter`'s first accepted one with EIO).
    let first ← termEnter
    let again ← termEnter (motion := true)
    let re ← termCtl (.reenter .buttons)
    let re2 ← termCtl (.reenter .buttons)
    report s!"entered {first}, again {again}, reentered {re} {re2}"
    discard <| termCtl .leave
    return 0
  | "reenter-modes" =>
    let first ← termEnter (motion := true)
    let off ← termCtl (.reenter .off)
    let motion ← termCtl (.reenter .anyMotion)
    let buttons ← termCtl (.reenter .buttons)
    report s!"entered {first}, reentered {off} {motion} {buttons}"
    discard <| termCtl .leave
    return 0
  | "left-in-write" =>
    -- The handler leaves the screen during the first write, and returns.
    discard <| termCtl .installHandlers
    report s!"entered {← termEnter}"
    discard <| termCtl .leave
    return 0
  | "ttou-caught" | "ttou-no-restart" | "ttou-default" | "ttou-blocked" | "ttou-ignored" | "ttou-no-tostop"
  | "ttou-foreground" =>
    -- SIGTTOU (22) as the scenario of `Tests/term_job.c` says, which stops this
    -- job before `enter`'s first write, and `reenter`'s, and puts it in the
    -- background there ("ttou-foreground" excepted).
    if mode == "ttou-ignored" then
      if ← ignoreSignal 22 then return 2
    else if mode != "ttou-default" then
      if (← catchSignals (← newKq) #[22]) != 0 then return 2
    if mode == "ttou-no-restart" then
      if (← noRestart 22) != 0 then return 2
    if mode == "ttou-blocked" then
      if ← blockSignal 22 then return 2
    report s!"entered {← termEnter}"
    if mode == "ttou-caught" || mode == "ttou-no-restart" then
      report s!"reentered {← termCtl (.reenter .buttons)}"
    return 0
  | "leave-background" =>
    discard <| termCtl .installHandlers
    let kq ← newKq
    setupKq kq
    if (← termEnter) != 0 then return 3
    report "ready"
    -- Until the harness has continued this job in the background.
    let .ok ev ← kqWait kq false | return 4
    unless ev.continued do return 4
    report s!"left {← termCtl .leave}"
    -- The harness's `fg` has given this job the foreground by now.
    report s!"again {← termCtl .leave}"
    return 0
  | "enter-background" =>
    discard <| termCtl .installHandlers
    let kq ← newKq
    setupKq kq
    report "ready"
    -- Until the harness has continued this job in the background.
    let .ok ev ← kqWait kq false | return 4
    unless ev.continued do return 4
    report s!"entered {← termEnter}"
    -- The harness's `fg` has given this job the foreground by now.
    report s!"again {← termEnter}"
    discard <| termCtl .leave
    return 0
  | "not-entered" =>
    discard <| termCtl .installHandlers
    let kq ← newKq
    setupKq kq
    report "ready"
    discard <| kqWait kq false -- the harness's SIGTERM
    return 5
  | "broken-pipe" =>
    -- SIGPIPE, which Lean ignores, back at its default, so that it gets the
    -- handler; stdout a pipe whose reader is closed once the screen is entered.
    defaultPipe
    discard <| termCtl .installHandlers
    let (r, w) ← Posix.pipe
    unless (← dup2 w 1) == .ok () do return 2
    if (← termEnter) != 0 then return 3
    close r
    let kq ← newKq
    setupKq kq
    report "ready"
    discard <| kqWait kq false -- the harness's SIGTERM
    return 5
  | "reenter-ignored" =>
    -- Lean's start has ignored SIGPIPE: no handler.
    discard <| termCtl .installHandlers
    if (← termEnter) != 0 then return 3
    report "ready"
    unless ← brokenWrite do return 4
    defaultPipe
    report s!"reentered {← termCtl (.reenter .buttons)}"
    -- The handler, then found ignored by a later install: no handler any more.
    discard <| termCtl .installHandlers
    if ← ignoreSignal 13 then return 2
    discard <| termCtl .installHandlers
    unless ← brokenWrite do return 4
    defaultPipe
    report s!"again {← termCtl (.reenter .buttons)}"
    -- The handler again, then ignored with no install after: the documented
    -- limit, so this `reenter` ends the process.
    discard <| termCtl .installHandlers
    if ← ignoreSignal 13 then return 2
    unless ← brokenWrite do return 4
    defaultPipe
    report s!"survived {← termCtl (.reenter .buttons)}"
    return 5
  | "reenter-late-kqueue" =>
    -- SIGPIPE at its default, so that it gets the handler; the `kqueue` of
    -- `installHandlers` fails with EMFILE (24; `Tests/exec_signal.c`).
    defaultPipe
    if ← setEnv "LEAN_POSIX_TEST_REFUSE_NEXT_KQUEUE" "24" then return 2
    discard <| termCtl .installHandlers
    report "installed"
    if (← termEnter) != 0 then return 3
    report "ready"
    -- Makes the `kqueue` that records.
    report s!"reentered {← termCtl (.reenter .buttons)}"
    -- Sent while ignored: no handler runs, so only the record ends the process,
    -- in this `reenter`.
    if ← ignoreSignal 13 then return 2
    unless ← brokenWrite do return 4
    defaultPipe
    report s!"survived {← termCtl (.reenter .buttons)}"
    return 5
  | _ =>
    discard <| termCtl .installHandlers
    if (← termEnter) != 0 then return 3
    report "ready"
    match mode with
    | "enter-twice" =>
      report s!"entered {← termEnter}"
      discard <| termCtl .leave
      return 0
    | "leave-refused" | "leave-refused-term" | "leave-refused-exec" =>
      -- The restore of the mode fails with EACCES (13; `Tests/exec_signal.c`).
      if ← setEnv "LEAN_POSIX_TEST_REFUSE_COOKED" "13" then return 2
      report s!"left {← termCtl .leave}"
      if mode == "leave-refused-term" then
        let kq ← newKq
        setupKq kq
        discard <| kqWait kq false -- the harness's SIGTERM
        return 5
      if mode == "leave-refused-exec" then
        if (← termCtl .handOver) != 0 then return 4
        if ← setEnv "LEAN_POSIX_TEST_NEXT" "after-refused" then return 2
        report s!"exec failed: {← execResume (← IO.appPath).toString true}"
        return 5
      let held ← termCtl .handOver
      discard <| termCtl .dropHanded
      -- Raw mode is on the terminal: it must not become the terminal as found.
      let entered ← termEnter
      let a ← termCtl .leave
      let b ← termCtl .leave
      report s!"held {held}, entered {entered}, again {a} {b}"
      return 0
    | "exec-failed" =>
      let before ← childEnv
      if (← termCtl .handOver) != 0 then return 4
      let handed_ ← childEnv
      let e ← execResume "/nonexistent/lean-posix" true
      let after ← childEnv
      let gone ← handedGone
      let unchanged (now : Option String) := before.isSome && now == before
      report s!"exec {e}, env {unchanged handed_} {unchanged after}, gone {gone}"
      reportChildMask
      report "waiting"
      let kq ← newKq
      setupKq kq
      discard <| kqWait kq false
      return 5
    | "exec-old" =>
      -- The next build is the harness, which has no constructor.
      if (← termCtl .handOver) != 0 then return 4
      let some dir := (← IO.appPath).parent | return 2
      report s!"exec failed: {← execResume (dir / "lean-posix-term-job").toString}"
      return 5
    | "exec-pending" =>
      if (← termCtl .handOver) != 0 then return 4
      if ← setEnv "LEAN_POSIX_TEST_SIGNAL_IN_EXEC" "15" then return 2
      if ← setEnv "LEAN_POSIX_TEST_NEXT" "die" then return 2
      report s!"exec failed: {← execResume (← IO.appPath).toString true}"
      return 5
    | "exec-blocked" =>
      -- SIGUSR1 (30), blocked here: another thread is given it.
      if ← blockSignal 30 then return 2
      if (← termCtl .handOver) != 0 then return 4
      if ← setEnv "LEAN_POSIX_TEST_SIGNAL_IN_EXEC" "30" then return 2
      let e ← execResume "/nonexistent/lean-posix" true
      report s!"exec {e}"
      let kq ← newKq
      setupKq kq
      discard <| kqWait kq false
      return 5
    | "exec-handler" =>
      -- The handler is held halfway on another thread (`Tests/exec_signal.c`).
      if ← setEnv "LEAN_POSIX_TEST_HOLD_RESTORE" "1" then return 2
      if ← setEnv "LEAN_POSIX_TEST_NEXT" "die" then return 2
      let kq ← newKq
      setupKq kq
      -- Blocked here, so that another thread is given it.
      if ← blockSignal 15 then return 2
      if (← Posix.kill (← IO.Process.getPID).toNat.toInt32 15) != 0 then return 2
      discard <| kqWait kq false -- the harness's key, once the handler is held
      if (← termCtl .handOver) != 0 then return 4
      report s!"exec failed: {← execResume (← IO.appPath).toString true}"
      return 5
    | "exec-loop" =>
      let kq ← newKq
      setupKq kq
      let rec go : Nat → IO UInt32
        | 0 => return 6
        | n + 1 => do
          -- Fails only once a handler is leaving the screen: its end is awaited.
          if (← termCtl .handOver) != 0 then
            discard <| kqWait kq false
            return 4
          if (← execResume "/nonexistent/lean-posix" true) != 2 then return 5
          if n == 999999900 then report "looping"
          go n
      go 1000000000
    | "overflow" =>
      report s!"first {← onFirstThread}"
      overflow (← IO.mkRef 0) 0; return 5
    | "overflow-worker" =>
      let task ← IO.asTask (prio := .dedicated) (do
        report s!"first {← onFirstThread}"
        overflow (← IO.mkRef 0) 0)
      discard <| IO.ofExcept task.get
      return 5
    | _ => return 2

/-- A successor that takes the terminal, hands it over again and executes the
harness, which says what it was handed and puts the terminal back. -/
def takeAndPassOn (name : String) (gone : Bool) : IO UInt32 := do
  let a ← termCtl .takeHanded
  if (← termCtl .handOver) != 0 then return 4
  report s!"{name}: gone {gone}, took {a}"
  let some dir := (← IO.appPath).parent | return 2
  report s!"exec failed: {← execResume (dir / "lean-posix-term-job").toString}"
  return 5

/-- `tests --resume`: the successor of `Tests/term_job.c`'s predecessor, or of
the one before it. -/
def resumed : IO UInt32 := do
  let gone ← handedGone
  match (← IO.getEnv "LEAN_POSIX_TEST_NEXT").getD "" with
  | "adopt" =>
    discard <| termCtl .installHandlers
    let a ← termCtl .takeHanded
    let b ← termCtl .takeHanded
    if (← termCtl .handOver) != 0 then return 4
    discard <| termCtl .dropHanded
    -- Raw mode is on the terminal: it must not become the terminal as found.
    let entered ← termEnter (motion := true)
    if (← termCtl .handOver) != 0 then return 4
    report s!"first: gone {gone}, took {a} {b}, entered {entered}"
    reportChildMask
    if ← setEnv "LEAN_POSIX_TEST_NEXT" "adopted" then return 2
    report s!"exec failed: {← execResume (← IO.appPath).toString true}"
    return 5
  | "adopted" => takeAndPassOn "second" gone
  | "old" => takeAndPassOn "old" gone
  | "carry" =>
    -- After the constructor: SIGHUP (1), ignored by the predecessor, and SIGTERM
    -- (15), which shows that it installed the handlers.
    report s!"hup {← disposition 1} term {← disposition 15}"
    takeAndPassOn "carry" gone
  | "malformed" =>
    report s!"malformed: gone {gone}, took {← termCtl .takeHanded}"
    return 0
  | "foreign" =>
    let term ← blocked 15
    report s!"foreign: gone {gone}, blocked {term}, took {← termCtl .takeHanded}"
    discard <| termCtl .leave
    return 0
  | "leave-refused" =>
    let a ← termCtl .takeHanded
    if ← setEnv "LEAN_POSIX_TEST_REFUSE_COOKED" "13" then return 2
    let b ← termCtl .leave
    let c ← termCtl .takeHanded
    let d ← termCtl .leave
    report s!"leave-refused: took {a}, left {b}, took {c}, left {d}, took {← termCtl .takeHanded}"
    return 0
  | "after-refused" =>
    let a ← termCtl .takeHanded
    report s!"after-refused: took {a}, left {← termCtl .leave}"
    return 0
  | "foreign-entered" =>
    if (← termEnter) != 0 then return 3
    let a ← termCtl .takeHanded
    discard <| termCtl .leave
    -- Taking writes nothing: the terminal stays as that leave put it back.
    report s!"foreign-entered: took {a}, left {← termCtl .takeHanded}"
    return 0
  | "foreign-pass" =>
    -- A child that inherited the variable passes it on: failed execs first,
    -- which keep it, then one to this program.
    let missing ← execResume "/nonexistent/lean-posix" true
    let nul ← execResume "/usr/bin/false\x00tail" true
    report s!"foreign-pass: exec {missing} {nul}, term {← blocked 15}"
    reportChildMask
    if ← setEnv "LEAN_POSIX_TEST_NEXT" "foreign-passed" then return 2
    report s!"exec failed: {← execResume (← IO.appPath).toString true}"
    return 5
  | "foreign-passed" =>
    let term ← blocked 15
    report s!"foreign-passed: gone {gone}, blocked {term}, took {← termCtl .takeHanded}"
    discard <| termCtl .leave
    return 0
  | next =>
    report s!"survived: {next}"
    return 1

/-- Each op of `c/term.c` from two unordered threads under ThreadSanitizer
(`Tests/term_threads.c`): every call succeeds and nothing is reported. -/
def termThreads (t : T) : IO Unit := do
  let some dir := (← IO.appPath).parent | t.check "the tests have a directory" false
  -- Its own options, so that none of the caller's lets a report pass.
  let out ← IO.Process.output
    { cmd := (dir / "lean-posix-term-threads").toString, env := #[("TSAN_OPTIONS", some "exitcode=66:abort_on_error=0")] }
  t.check "each termCtl op, run from two unordered threads, succeeds, and ThreadSanitizer reports nothing"
    (out.exitCode == 0) s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

/-- `Tests/term_job.c`'s scenarios, each in a session of its own. -/
def termStops (t : T) : IO Unit := do
  let self ← IO.appPath
  let some dir := self.parent | t.check "the tests have a directory" false
  for (scenario, name) in [
      ("enter-twice", "entering the full screen twice, leave puts the terminal back as first found"),
      ("enter-refused", "an enter whose change of mode fails gives 1 and writes nothing, the screen not entered, or kept with the terminal as found"),
      ("two-threads", "a termCtl on one thread waits while another thread's enter runs"),
      ("enter-background", "enter in the background stops by SIGTTOU, having written nothing, gives 1 once continued, and goes through when called again in the foreground"),
      ("short-writes", "enter, an enter again and reenter finish short and interrupted writes, all arriving once and in order, and a write that fails otherwise drops the rest of its sequence only"),
      ("reenter-modes", "reenter turns every mouse report enter can turn on off before the screen and the reports of its mode"),
      ("left-in-write", "nothing of the screen is written once a handler has left it during a write and returned"),
      ("ttou-caught", "enter and reenter put in the background under TOSTOP with SIGTTOU caught drop what they would write and return"),
      ("ttou-no-restart", "the same with SIGTTOU caught without SA_RESTART"),
      ("ttou-default", "enter put in the background under TOSTOP with SIGTTOU at its default stops at each try, and writes the screen in the foreground"),
      ("ttou-blocked", "an interrupted write of enter in the background with SIGTTOU caught and blocked is made again"),
      ("ttou-ignored", "an interrupted write of enter in the background with SIGTTOU ignored is made again"),
      ("ttou-no-tostop", "an interrupted write of enter in the background without TOSTOP is made again"),
      ("ttou-foreground", "an interrupted write of enter in the foreground under TOSTOP with SIGTTOU caught is made again"),
      ("leave-background", "leave in the background stops by SIGTTOU, gives EINTR once continued, and puts the terminal back as found when called again in the foreground"),
      ("leave-refused", "a leave whose restore of the mode fails gives the errno, writes nothing and keeps the terminal as found, which an enter keeps and a later leave puts back"),
      ("leave-refused-term", "a signal after a leave whose restore failed leaves the screen and puts the terminal back as found"),
      ("leave-refused-exec", "a screen whose leave failed is handed to the next build still entered, whose leave leaves it and puts the terminal back"),
      ("term-refused", "a signal whose handler's restore of the mode fails still leaves the screen"),
      ("reenter-refused", "a signal that ends the process in reenter still leaves the screen when the restore of the mode fails"),
      ("exec-handler-refused", "execResume ending the process for a handler held halfway still leaves the screen when the restore of the mode fails"),
      ("foreground", "continued in the foreground: SIGCONT is reported, a read in canonical mode does not wait, reenter makes the terminal raw and the queued key is read"),
      ("background", "continued in the background: reenter stops by SIGTTOU, ignored and blocked though it was, having written nothing, and goes through in the foreground"),
      ("term-ttou", "SIGTERM to a background job stopped by SIGTTOU ends it, the screen left, the shell's terminal mode kept"),
      ("term-stop", "SIGTERM to a background job stopped by SIGSTOP ends it the same way"),
      ("term-running", "SIGTERM to a job running in the background ends it, the screen left, the shell's terminal mode kept"),
      ("orphan", "reenter in an orphaned process group gives EIO, and nothing more is written"),
      ("reenter-ignored", "reenter outlives a SIGPIPE sent while the last installHandlers left it ignored, and ends the process for one sent while ignored after the last installHandlers gave it the handler"),
      ("reenter-late-kqueue", "after an installHandlers that got no kqueue, reenter makes one that records the signals given the handler: a later reenter ends the process for one sent while ignored"),
      ("signal-in-restore", "the same signal sent again before the handler's restore of the mode finds the terminal put back"),
      ("term-not-entered", "a signal with the handlers installed and no full screen ends the process, nothing written"),
      ("signal-in-leave", "the same signal sent again during the handler's write finds the terminal put back"),
      ("broken-pipe", "a signal with stdout a broken pipe and SIGPIPE caught ends the process by SIGPIPE, the terminal put back"),
      ("handover-term", "a SIGTERM pending across the exec ends the next build in its constructor, the screen left, the terminal as found"),
      ("handover-malformed-term", "a hand-over that cannot be read: the screen left, the terminal cooked, the pending SIGTERM then ends it"),
      ("handover-cooked-term", "a terminal not left raw is not taken and nothing is written, and the pending SIGTERM is let in"),
      ("handover-adopt", "the constructor takes the terminal, takeHanded succeeds again and again, enter never saves the raw mode, the mouse mode travels on, children start unblocked, and a second build takes it the same way"),
      ("handover-old", "an older build's hand-over is taken, its mouse mode unknown"),
      ("handover-foreign", "another process's hand-over is left to takeHanded, the mask too"),
      ("handover-leave-refused", "a handed terminal stays held, the screen not left, after a leave whose restore failed, until a leave puts it back"),
      ("handover-foreign-entered", "takeHanded in a screen this process entered refuses another process's hand-over, and leave puts back the terminal that enter found; the hand-over is held still"),
      ("handover-foreign-pass", "execResume with successorTakes passes another process's hand-over on with nothing blocked, and keeps it when the exec fails"),
      ("handover-carry", "a signal ignored over the exec stays ignored by the constructor, and a successor hands the mouse mode it took on to the next build"),
      ("handover-malformed", "a hand-over that cannot be read leaves the screen and cooks the terminal left raw before main, and takeHanded finds none"),
      ("exec-old", "a next build with no constructor gets the hand-over in its environment: 256 hex digits, once, with this pid and the mouse mode, the terminal as found"),
      ("exec-failed", "a hand-over and a failed execResume leave the environment as it was, as a child gets it; children are unblocked and the handlers in place"),
      ("exec-mask", "a failed execResume puts the thread's mask back exactly and drops the hand-over"),
      ("exec-pending", "a SIGTERM sent while execResume holds the signals is sent on to its thread, pends across the exec and ends the next build, the screen left"),
      ("exec-signal", "SIGTERM during repeated failing execResumes ends the process, the screen left"),
      ("exec-blocked", "a signal the exec thread had blocked is not sent on to it: it ends the process inside execResume as outside"),
      ("exec-handler", "a handler already ending the process on another thread is not cut short by execResume: the screen left, no next build"),
      ("overflow-main", "a stack overflow in main restores the terminal"),
      ("overflow-worker", "a stack overflow on a task's thread restores the terminal"),
      ("overflow-first-thread", "a stack overflow on the process's first thread restores the terminal"),
      ("trap", "SIGTRAP leaves the screen and ends the process by SIGTRAP")] do
    let out ← IO.Process.output
      { cmd := (dir / "lean-posix-term-job").toString, args := #[scenario, self.toString], setsid := true }
    t.check name (out.exitCode == 0) s!"{out.exitCode} {out.stdout.quote} {out.stderr.quote}"

/-- After a signal this process sent itself, which is to end it: nothing is
watched, so the wait ends only with the process, whichever thread the signal's
handler runs on. The deadline only fails a run that would hang: "survived", and
the caller's exit 0. -/
def outlive : IO Unit := do
  discard <| kqWaitFor (← newKq) 60000
  IO.print "survived"

def main (args : List String) : IO UInt32 := do
  match args with
  | ["silent"] => return 0
  | ["flood"] =>
    IO.print flooded
    (← IO.getStdout).flush
    return 0
  | ["win-size"] =>
    let (rows, cols) ← winSize
    IO.println s!"{rows} {cols}"
    (← IO.getStdout).flush
    return 0
  | ["exec-fails"] => exec #["/nonexistent/lean-posix"] "lean-posix exec"; return 0
  | ["exec"] => exec #["echo", "became"] "exec"; return 1
  | ["exec-loop-start", n] =>
    IO.println "ready"
    (← IO.getStdout).flush
    discard <| (← IO.getStdin).getLine
    exec #[(← IO.appPath).toString, "exec-loop", n] "exec-loop-start"
    return 1
  | ["exec-loop", n] =>
    match n.toNat? with
    | some (k + 1) => exec #[(← IO.appPath).toString, "exec-loop", toString k] "exec-loop"; return 1
    | _ =>
      IO.println "end"
      (← IO.getStdout).flush
      discard <| (← IO.getStdin).getLine
      return 0
  | ["default-pipe"] =>
    defaultPipe
    exec #["/bin/sh", "-c", "kill -s INT $$; kill -s PIPE $$; echo survived"] "default-pipe"; return 1
  | ["lock-handed", path, fd] =>
    match ← lockHanded path (fd.toNat?.getD 0).toUInt32 with
    | .ok _ => return 0
    | .error e => return if e < 255 then e else 255
  | ["lock-dir-hold", path] =>
    if (← lockDir path) matches .error _ then return 1
    IO.println "held"
    (← IO.getStdout).flush
    discard <| (← IO.getStdin).getLine
    return 0
  | ["lock-dir-signal", path] =>
    let kq ← newKq
    if (← catchSignals kq #[30]) != 0 then return 2
    if (← noRestart 30) != 0 then return 3
    let main_ ← thisThread
    let stdin ← IO.getStdin
    let stdout ← IO.getStdout
    let _ ← IO.asTask (prio := .dedicated) do
      discard <| stdin.getLine
      let seen ← inCallWithin main_ 131 1000000
      if seen == 1 then
        let r ← signalThread main_ 30
        stdout.putStrLn s!"sent {r}"
      else
        stdout.putStrLn s!"not seen in flock: {seen}"
      stdout.flush
    stdout.putStrLn "ready"
    stdout.flush
    let r ← lockDir path
    stdout.putStrLn (match r with | .ok _ => "locked" | .error e => s!"gave up: errno {e}")
    stdout.flush
    return 0
  | ["next-event-signal", path] =>
    let signalKq ← newKq
    if (← catchSignals signalKq #[30]) != 0 then return 2
    if (← noRestart 30) != 0 then return 3
    let .ok d ← openEvents path | return 4
    -- Its write end stays open, unwritten while the directory's write succeeds.
    let (r, w) ← Posix.pipe
    let watch ← watched (← IO.Process.getPID) r (some d)
    let main_ ← thisThread
    let helper ← IO.asTask (prio := .dedicated) do
      let seen ← inCallWithin main_ 363 1000000
      let sent ← if seen == 1 then some <$> signalThread main_ 30 else pure none
      try IO.FS.writeFile (System.FilePath.mk path / "after") ""
      catch e =>
        discard <| writeAll w (bytes "x")
        throw e
      return s!"seen {seen} sent {(sent.map toString).getD "none"}"
    let got ← nextEvent watch.kq
    IO.println s!"{← IO.ofExcept helper.get} {repr got}"
    return 0
  | ["drain-steal"] =>
    let (r, w) ← Posix.pipe
    -- The descriptor LEAN_POSIX_TEST_STEAL_READ names; the write end stays open.
    unless (← dup2 r 200) == .ok () do return 2
    discard <| writeAll w (bytes "abc")
    IO.println (text (← drainNow 200))
    return 0
  | ["once-hooks"] => onceHooks; return 0
  | ["traced-stop"] => tracedStop
  | ["traced-wait"] => tracedWait; return 0
  | ["fifo-read", fifo] => fifoRead fifo
  | ["fifo-watch", fifo] => fifoWatch fifo
  | ["pread-eintr", file] => preadEintr file; return 0
  | ["size-hint", how, file, offset, n] => sizeHint how file offset.toNat! n.toNat!; return 0
  | ["unreaped-refused"] => unreapedRefused; return 0
  | ["once-gone"] => onceGone; return 0
  | ["once-emfile"] => onceEmfile
  | ["once-ignore-exec"] =>
    if ← ignoreSignal 20 then return 1
    exec #[(← IO.appPath).toString, "once-inherited"] "exec"
    return 1
  | ["once-inherited"] => onceInherited; return 0
  | ["exec-empty"] =>
    exec #[] "x"
    IO.println "returned"
    return 0
  | ["exec-no-memory"] =>
    -- An exec that ran would be `true`'s, which says nothing.
    exec (Array.replicate 12345 "true") "x"
    IO.println "returned"
    return 0
  | ["refused-pids"] =>
    -- Nothing is refused or signalled before the guard has answered.
    unless (← kill 0x7fffffff 0) == 0 do IO.println "unguarded"; return 1
    for pid in ([0, -1, -2147483648] : List Int32) do
      IO.println s!"{pid} {← kill pid 0} {← kill pid 9} {← killNow pid}"
    return 0
  | ["path-eacces"] =>
    match ← trySpawn #["lean-posix-echo"] with
    | .ok pid => return (← waitpid pid)
    | .error f => IO.println s!"{f.stage} {f.errno}"; return 0
  | "path-name" :: name :: record =>
    let fd ← match record with
      | [path] => match ← lockFile path false with
        | .ok fd => pure (some fd)
        | .error _ => return 2
      | _ => pure none
    match ← trySpawn #[name] (record := fd) with
    | .ok pid => return (← waitpid pid)
    | .error f => IO.println s!"{f.stage} {f.errno}"; return 0
  | ["pipe-low", mode] =>
    -- Descriptors closed here, as in `cwd-closed-stdin`; stdout kept for the
    -- answer, or a copy of it above 2 when 1 is closed too.
    let closed (fd : UInt32) : IO Bool := return match ← winSizeOf fd with | .error 9 => true | _ => false
    if mode == "full" || mode == "full-second" then
      -- Every number taken, in at most 100 dups under a limit of 64; then 0 and
      -- the last freed, so the pipe takes both and cannot move its first end
      -- above 2. With 2 freed too it takes 0 and 2, moves the first to the last
      -- and cannot move the second.
      let mut taken : List UInt32 := []
      for _ in [0:100] do
        let .ok d ← dupPrivate 1 | break
        taken := d :: taken
      let some last := taken.head? | return 1
      let freed : List UInt32 := if mode == "full" then [0, last] else [0, 2, last]
      for fd in freed do close fd
      let emfile ← strerror 24
      let threw ← try
          discard Posix.pipe
          pure "made"
        catch e => pure (if toString e == s!"pipe: {emfile}" then "threw EMFILE" else toString e)
      let mut got : List UInt32 := []
      for _ in freed do
        let .ok d ← dupPrivate 1 | return 2
        got := got ++ [d]
      let none_ := (← dupPrivate 1) matches .error 24
      IO.println s!"{threw}, {if got == freed && none_ then s!"{freed.length} free" else "lost"}"
      return 0
    let (outR, outW) ← Posix.pipe
    let .ok out ← dupPrivate 1 | return 1
    if out ≤ 2 || outR ≤ 2 || outW ≤ 2 then return 99
    let low : List UInt32 := if mode == "0" then [0] else [0, 1, 2]
    for fd in low do close fd
    let (r, w) ← Posix.pipe
    let above := r > 2 && w > 2
    let still ← low.allM closed
    -- The read end given to a child as its stdin, which `trySpawn` takes only above 2.
    let said ← match ← trySpawn #["cat"] #[] r outW inherit with
      | .error f => pure s!"{f.stage} {f.errno}"
      | .ok pid =>
        discard <| writeAll w "m".toUTF8
        close w
        discard <| waitpid pid
        pure ""
    -- And again with `devNull` and `keep`, the child's 0 closed in this process.
    let again ← match ← trySpawn #["/bin/sh", "-c", "printf m"] #[] devNull outW devNull (keep := some #[]) with
      | .error f => pure s!"{f.stage} {f.errno}"
      | .ok pid =>
        discard <| waitpid pid
        pure ""
    -- Read to its end, so a child that wrote nothing shows rather than holds this.
    close outW
    let wrote := text (← readAll outR)
    discard <| writeAll out s!"{if above then "above 2" else "low"}, {mode} {if still then "closed" else "taken"}, read {wrote}{said}{again}\n".toUTF8
    return 0
  | ["signals"] =>
    let kq ← newKq
    if (← catchSignals kq #[9]) != 22 then IO.println "SIGKILL caught"; return 1
    if (← catchSignals kq #[15, 1, 2]) != 0 then return 2
    let self := (← IO.Process.getPID).toInt32
    if (← kill self 15) != 0 || (← kill self 1) != 0 then return 3
    let a ← nextSignal kq
    let b ← nextSignal kq
    let child ← waitOutcome (← spawn #["/bin/sh", "-c", "kill -s INT $$; exit 7"])
    let say : Except UInt32 UInt32 → String
      | .ok s => toString s
      | .error e => s!"error {e}"
    let c := match child with | .signaled s => toString s | .exited e => s!"exit {e}"
    IO.println s!"{say a} {say b} {c}"
    return 0
  | ["alarm"] =>
    startWatchdog 30 -- delay: test deadline: this child, for a SIGALRM that never comes
    let kq ← newKq
    if (← catchSignals kq #[14]) != 0 then return 2
    let start ← IO.monoMsNow
    alarm 1 -- delay: external deadline: alarm's own seconds, which the test is of
    let got ← nextSignal kq
    -- A lower bound on when it is seen: 900 ms, under the second by a margin
    -- between this clock and the timer's. A signal sent at once fails it unless
    -- this process is held up that long.
    IO.println s!"{repr got} {decide ((← IO.monoMsNow) - start ≥ 900)}"
    return 0
  | ["sigchld-wait"] =>
    startWatchdog 30 -- delay: test deadline: this child, for a `wait` that never returns
    let sh (script : String) := IO.Process.spawn
      { cmd := "/bin/sh", args := #["-c", script], stdin := .piped }
    let before ← sh "read x; exit 3"
    let kq ← newKq
    if (← catchSignals kq #[20]) != 0 then return 2
    let after ← sh "read x; exit 4"
    before.stdin.putStrLn ""
    before.stdin.flush
    let a ← before.wait
    after.stdin.putStrLn ""
    after.stdin.flush
    let b ← after.wait
    IO.println s!"{a} {b} {repr (← nextSignal kq)}"
    return 0
  | ["wait-eintr", file] =>
    startWatchdog 30 -- delay: test deadline: this child, for a wait that never returns
    waitEintr file
    return 0
  | ["own-session"] =>
    -- Started with `setsid`: the session's id is this process's pid.
    let .ok me ← processIdentity (← IO.Process.getPID) | return 1
    match ← killSession me with
    | .error (.errno e) => IO.println s!"{e}"
    | r => IO.println s!"ran {repr r}"
    return 0
  | ["spawn-signals", record] => spawnSignalsParent record
  | ["spawn-task-signals"] => spawnTaskSignals
  | ["spawn-record", record, ran] =>
    let .ok fd ← lockFile record false | return 2
    match ← trySpawn #["/usr/bin/touch", ran] (record := some fd) with
    | .ok pid => IO.println s!"ran {← waitpid pid}"
    | .error f => IO.println s!"{f.stage} {f.errno}"
    return 0
  | ["spawn-held", hook, record, other] => spawnHeld hook record other
  | ["spawn-lock", kind, record] => spawnLockHeld kind record
  | ["spawn-orphan", record] =>
    -- The inserted library ends this process, or has it execute `cat`, inside the spawn,
    -- or holds the helper there until the test has ended this process (`recordBarrier`).
    let .ok fd ← lockFile record false | return 2
    discard <| trySpawn #["/bin/echo", "ran"] (record := some fd)
    return 3
  | ["kill-faults", pid, boot, start, rounds] =>
    let who : ProcessIdentity :=
      { boot, pid := (pid.toNat?.getD 0).toUInt32, startAbstime := (start.toNat?.getD 0).toUInt64 }
    let members ← sessionMembers who.pid
    IO.println (reprStr members)
    -- A listing that names something else could keep `killSession` waiting for ever.
    if let .ok m := members then
      if !m.isEmpty && m != #[who.pid] then return 7
    IO.println (reprStr (← killSession who (rounds.toNat?.getD 0).toUInt32))
    return 0
  | ["winch"] =>
    let kq ← newKq
    setupKq kq
    let say : IO Unit := do
      let (rows, cols) ← winSize
      IO.print s!"{rows} {cols}\n"
      (← IO.getStdout).flush
    -- The first event each time: exactly a new window size, then exactly input.
    say
    let first ← kqWait kq false
    unless first == .ok { resized := true } do IO.println s!"not resized: {repr first}"; return 4
    say
    let second ← kqWait kq false
    unless second == .ok { input := true } do IO.println s!"not input: {repr second}"; return 5
    IO.println "input"
    return 0
  | ["watch-refused", dir] =>
    -- The descriptors the inserted library knows: 200 the pipe, 201 `dir`.
    let (r, _) ← Posix.pipe
    let .ok d ← openEvents dir | return 2
    unless (← dup2 r 200) == .ok () && (← dup2 d 201) == .ok () do return 3
    let free ← lowestFree
    let w ← watchSession (← IO.Process.getPID) 200 (some 201)
    if let .ok w := w then close w.kq
    IO.println s!"{sayErrno w} {← nonblocking 200} {(← lowestFree) == free}"
    return 0
  | ["kq-emfile"] =>
    let me ← IO.Process.getPID
    let (r, _) ← Posix.pipe
    let held ← newKq
    let (input, wr) ← Posix.pipe
    let child ← spawn #["/bin/cat"] #[] input (keep := some #[])
    close input
    -- Every descriptor taken, in at most 100 dups under the limit of 64.
    let mut taken : List UInt32 := []
    for _ in [0:100] do
      let .ok d ← dupPrivate r | break
      taken := d :: taken
    let session ← watchSession me r none
    let kq ← kqOpen
    let w ← watchExits #[me, me]
    let failed := w.watching.isEmpty && w.gone.isEmpty && w.failed == #[(me, 24)]
    let first ← w.wait
    w.close
    let waits := (first, ← w.waitAny, ← (← watchExits #[]).wait)
    -- A first watch of a pid needs no descriptor, a second one does.
    let fresh ← watchExit held child
    let again ← watchExit held child
    -- The watch the refused call left, not one made anew, reports the exit.
    close wr
    let ended ← waitUnreaped child
    -- The one `wr` left free taken again: of the exited process too, EMFILE.
    let .ok _ ← dupPrivate r | return 3
    let exited ← watchExit held child
    let left ← kqWait held true
    let kept := ended == .ok () && left == .ok { exited := #[child] }
    discard <| waitpid child
    let some last := taken.head? | return 1
    close last
    IO.println s!"{sayErrno session} {sayErrno kq} {failed} {sayErrno (← kqOpen)} {waits.1} {waits.2.1} {waits.2.2} {fresh} {again} {exited} {kept}"
    return 0
  | ["kq-setup-closed", mode] =>
    -- Stdin closed here, before the kqueue takes its number or after.
    if mode == "kq-takes-0" then close 0
    let kq ← newKq
    if mode == "kq-takes-0" then
      if kq != 0 then return 99
    else close 0
    let r ← kqSetup kq
    let self := (← IO.Process.getPID).toInt32
    if (← kill self 28) != 0 || (← kill self 19) != 0 then return 3
    -- A kqueue records a signal as it is sent, so a look finds both.
    let .ok ev ← kqWait kq true | return 4
    IO.println s!"{sayErrno r} {ev.resized} {ev.continued}"
    return 0
  | ["short-pidinfo"] =>
    let r ← processStartAfter (← IO.Process.getPID) 2
    IO.println s!"{r >>> 63 == 1} {r &&& 0xffffffff}"
    return 0
  | ["open-pty-emfile"] =>
    -- Every descriptor taken, in at most 100 dups under the limit of 64.
    let mut taken : List UInt32 := []
    for _ in [0:100] do
      let .ok d ← dupPrivate 0 | break
      taken := d :: taken
    let none_ ← openPty
    let some last := taken.head? | return 1
    close last
    let one ← openPty
    let again ← dupPrivate 0
    let say : Except UInt32 (UInt32 × UInt32) → String
      | .ok _ => "ok"
      | .error e => toString e
    IO.println s!"{say none_} {say one} {if again matches .ok _ then "freed" else "kept"}"
    return 0
  | ["dup-limit"] =>
    let (r, w) ← Posix.pipe
    let say {α : Type} (x : Except UInt32 α) : String :=
      match x with
      | .ok _ => "ok"
      | .error e => toString e
    let closed ← dupPrivate 999
    -- Every descriptor taken, in at most 100 copies under the limit of 64.
    let mut taken : List UInt32 := []
    let mut stopped : Option UInt32 := none
    for _ in [0:100] do
      match ← dupPrivate w with
      | .ok d => taken := d :: taken
      | .error e => stopped := some e; break
    let some errno_ := stopped | return 1
    let full : Except UInt32 Unit := .error errno_
    let some last := taken.head? | return 2
    let from_ ← dup2 999 w
    -- `drainNow`, which never waits: a byte that does not reach `r` fails the
    -- check instead of hanging it.
    let kept := if (← writeAll w (bytes "k")) == 0 && text (← drainNow r) == "k" then "kept" else "lost"
    let past ← dup2 w 64
    let onto ← dup2 r last
    let same ← dup2 w w
    close last
    -- Onto itself, a number under the limit that is not open.
    let none_ ← dup2 last last
    let again ← dupPrivate w
    let freed := match again with
      | .ok d => if d == last then "freed" else s!"{d}, not {last}"
      | .error e => toString e
    IO.println s!"closed {say closed} full {say full} from {say from_} {kept} past {say past} onto {say onto} same {say same} none {say none_} again {freed}"
    return 0
  | ["dup-spawn"] =>
    -- The descriptor LEAN_POSIX_TEST_SPAWN_AT_COPY names, left inheritable by
    -- dup2: the inserted library starts a child as soon as a copy of it exists.
    let (r, _) ← Posix.pipe
    unless (← dup2 r 200) == .ok () do return 2
    let .ok _ ← dupPrivate 200 | return 3
    return 0
  | ["login-tty"] =>
    -- Reports on a copy of stdout, a pipe, which loginTty replaces.
    let .ok out ← dupPrivate 1 | return 3
    let say : Except UInt32 Unit → String
      | .ok () => "ok"
      | .error e => toString e
    let bad ← loginTty 999
    let (pr, pw) ← Posix.pipe
    let pipe_ ← loginTty pw
    close pr; close pw
    let .ok (m, s) ← openPty | return 2
    let r ← loginTty s
    -- Closed once copied onto 0, 1 and 2, checked before anything could reuse it.
    let closed := s > 2 && (← winSizeOf s) matches .error 9
    let stdio ← [0, 1, 2].allM isatty
    -- /dev/tty opens only for a process with a controlling terminal.
    let owned ← (do discard <| IO.FS.Handle.mk "/dev/tty" .read; pure true) <|> pure false
    IO.print "x"
    (← IO.getStdout).flush
    let got := text (← read m 8)
    let h ← IO.FS.Handle.mk s!"/dev/fd/{out}" .write
    h.putStr s!"{say bad} {say pipe_} {say r} {closed} {stdio} {owned} {got}\n"
    h.flush
    return 0
  | ["ctty-spawn"] =>
    let .ok (m, s) ← openPty | IO.println "openPty failed"; return 0
    match ← trySpawn #["true"] #[] s s s (setsid := true) (ctty := true) with
    | .ok pid => discard <| waitpid pid; IO.println "ran"
    | .error f => IO.println s!"{f.stage} {f.errno}"
    close s; close m
    return 0
  | ["cwd-closed-stdin", dir] =>
    -- Its 0 closed here, just before the spawns (one closed by whoever starts
    -- this program is taken by the runtime as it starts): the spawn's
    -- descriptor of `dir` takes no number the child's own 0 would show, with
    -- `keep` too. The child is a shell, which opens nothing at 0 as it starts.
    close 0
    let pid ← spawn #["/bin/sh", "-c", "if (: 9<&0) 2>/dev/null; then echo 0 open; else echo 0 closed; fi"]
      (keep := some #[]) (cwd := some dir)
    discard <| waitpid pid
    let pid ← spawn #["/bin/pwd", "-P"] (cwd := some dir)
    discard <| waitpid pid
    return 0
  | ["record-closed-stdin", path] =>
    -- Its 0 closed here, as in `cwd-closed-stdin`, after the record's file is
    -- open, so that the result pipe is the first to find the number free. The
    -- child is a shell, which opens nothing at 0 as it starts.
    let .ok fd ← lockFile path false | return 1
    close 0
    let pid ← spawn #["/bin/sh", "-c", "if (: 9<&0) 2>/dev/null; then echo 0 open; else echo 0 closed; fi"]
      (keep := some #[]) (record := some fd)
    let code ← waitpid pid
    unlock fd
    return code
  | ["record-closed-stdout", path] =>
    -- Its 0 and 1 closed here, as in `cwd-closed-stdin`, once the record's file
    -- and the stdout pipe are open above them, so that the result pipe is the
    -- first to find the numbers free. Exits 99 when the descriptors did not take
    -- such numbers, 100 plus the errno of a spawn that failed, 98 when what the
    -- child wrote did not arrive on the pipe, 97 when its record is not there.
    let .ok fd ← lockFile path false | return 99
    let (r, w) ← Posix.pipe
    if fd ≤ 2 || r ≤ 2 || w ≤ 2 then return 99
    close 0; close 1
    match ← trySpawn #["/bin/sh", "-c", "printf m"] #[] inherit w (record := some fd) with
    | .error f =>
      IO.eprintln s!"{repr f}"
      return 100 + f.errno
    | .ok pid =>
      close w
      let said := text (← read r 8)
      let code ← waitpid pid
      unlock fd
      if said != "m" then return 98
      match SpawnRecord.parse (← IO.FS.readFile path) with
      | some (.identity p _) => return if p.pid == pid then code else 97
      | _ => return 97
  | ["devnull-closed-stdin"] =>
    -- Its 0 closed here, as in `cwd-closed-stdin`, once the stdin pipe is open
    -- above it, so that /dev/null is the first to find the number free. The
    -- child exits 0 when its stdout is the file `/dev/null` is; 99 and 100 plus
    -- the errno as in `record-closed-stdout`.
    let (r, w) ← Posix.pipe
    if r ≤ 2 || w ≤ 2 then return 99
    close 0
    match ← trySpawn #["/bin/sh", "-c", "[ /dev/fd/1 -ef /dev/null ]"] #[] r devNull with
    | .error f =>
      IO.eprintln s!"{repr f}"
      return 100 + f.errno
    | .ok pid => waitpid pid
  | ["kept-std", case, path] =>
    -- Exits with the bits (1, 2, 4) of the 0, 1 and 2 open in a child spawned
    -- with `keep`; 99 when the descriptors did not take the numbers meant, 100
    -- plus the errno of a spawn that failed. The child is a shell, which looks
    -- without opening anything at them. `explicit` exits 98 unless the child's 0
    -- is a character device (`/dev/null`) and what it writes to its 1 arrives on
    -- the pipe given as `stdout`. `record` spawns through the helper, `path` the
    -- record's file, opened while 0 is still taken (99 when it cannot be), and
    -- exits 97 when no record is in it.
    let mut out := inherit
    let mut in_ := inherit
    let mut record := none
    let mut marker := none
    if case == "record" then
      let .ok fd ← lockFile path false | return 99
      record := some fd
    if case == "kqueue" || case == "record" then
      close 0
      if (← newKq) != 0 then return 99
    else if case != "inherit" then
      -- Close-on-exec copies of a pipe's end, put on 0, 1 and 2: each takes the
      -- lowest free number. The marker's pipe is made once those are taken.
      let (source, _) ← Posix.pipe
      if source ≤ 2 then return 99
      close 0; close 1; close 2
      for n in ([0, 1, 2] : List UInt32) do
        let .ok copy ← dupPrivate source | return 99
        if copy != n then return 99
      if case == "explicit" then
        let (c, d) ← Posix.pipe
        in_ := devNull
        out := d
        marker := some (c, d)
    let say := if marker.isSome then "[ -c /dev/fd/0 ] && printf m; " else ""
    match ← trySpawn #["/bin/sh", "-c",
        say ++ "r=0; [ -e /dev/fd/0 ] && r=$((r+1)); [ -e /dev/fd/1 ] && r=$((r+2)); [ -e /dev/fd/2 ] && r=$((r+4)); exit $r"]
        #[] in_ out (keep := some #[]) (record := record) with
    | .ok pid =>
      let code ← waitpid pid
      if let some (r, w) := marker then
        -- Closed first: with nothing written the read finds the pipe's end.
        close w
        if text (← read r 8) != "m" then return 98
      if record.isSome then
        if (SpawnRecord.parse (← IO.FS.readFile path)).isNone then return 97
      return code
    | .error f => return 100 + f.errno
  | ["open-fds", limit] =>
    -- An ioctl on each number, which opens nothing: EBADF (9) when it is closed.
    let open_ ← (List.range (limit.toNat?.getD 0)).filterM fun fd => do
      return match ← winSizeOf fd.toUInt32 with | .error 9 => false | _ => true
    IO.print s!"{" ".intercalate (open_.map toString)}\n"
    return 0
  | ["watchdog"] =>
    -- Both ends of the pipe held here and nothing written: the read never returns.
    let (r, _w) ← Posix.pipe
    watchdogSection "stuck"
    let t : T := { bad := ← IO.mkRef 0 }
    -- Before the watchdog starts, so that its second is the read's alone.
    t.check "before the wait" true
    -- A child that holds this stderr, says so there, and ends only with the stdin
    -- it is given; waited for until it has said it.
    let (said, say) ← Posix.pipe
    discard <| spawn #["/bin/sh", "-c", "echo 'the child holds stderr' >&2; echo; exec /bin/cat >/dev/null"]
      (stdout := say)
    close say
    discard <| read said 1
    close said
    startWatchdog 1
    discard <| read r 1
    return 0
  | ["supervise", mode] => supervise mode
  | ["child", mode] =>
    supervised
    main [mode]
  -- Stand-ins for the suite, which `supervisorEnds` supervises.
  | ["exits"] =>
    IO.println "ok   before the exit"
    (← IO.getStdout).flush
    IO.eprintln "to stderr"
    return 7
  | ["stops"] =>
    IO.println "ok   before the stop"
    (← IO.getStdout).flush
    discard <| kill (← IO.Process.getPID).toInt32 17
    outlive
    return 0
  | ["killed"] =>
    IO.println "ok   before the signal"
    (← IO.getStdout).flush
    discard <| kill (← IO.Process.getPID).toInt32 9
    outlive
    return 0
  | ["floods"] =>
    IO.print flood.get
    return 0
  | ["waits"] =>
    IO.println s!"{← IO.Process.getPID}"
    (← IO.getStdout).flush
    -- Ends with its stdin too, so that a run whose supervisor's end goes unseen
    -- does not stay behind the tests.
    discard <| (← IO.getStdin).readToEnd
    return 0
  | ["term"] =>
    if (← termCtl (.enter .buttons)) != 0 then return 3
    IO.print "inside"
    (← IO.getStdout).flush
    discard <| termCtl .leave
    return 0
  | ["term-hand-over"] =>
    if (← termCtl (.enter .buttons)) != 0 then return 3
    let before ← childEnv
    let put ← termCtl .handOver
    let own := (← IO.getEnv "LEAN_POSIX_TERMIOS").isNone
    let without := own && before.isSome && !contains (before.getD "") "LEAN_POSIX_TERMIOS="
    let same := (← childEnv) == before
    discard <| termCtl .dropHanded
    -- Left first each time, as a screen entered here refuses any hand-over.
    discard <| termCtl .leave
    let dropped ← termCtl .takeHanded
    if (← termCtl (.enter .buttons)) != 0 then return 3
    discard <| termCtl .handOver
    let nulTakes ← execResume "/usr/bin/false\x00tail" (successorTakes := true)
    -- 1: the `execResume` that refused the path dropped the hand-over.
    discard <| termCtl .leave
    let tookTakes ← termCtl .takeHanded
    if (← termCtl (.enter .buttons)) != 0 then return 3
    unless nulTakes == 22 && tookTakes == 1 do
      IO.print s!"execResume NUL with successorTakes {nulTakes} took {tookTakes}."
      return 5
    discard <| termCtl .handOver
    let nulPlain ← execResume "/usr/bin/false\x00tail"
    unless nulPlain == 22 do return 6
    -- Held still after the refused call without `successorTakes`.
    let e ← execResume "/nonexistent/lean-posix"
    let still := (← IO.getEnv "LEAN_POSIX_TERMIOS").isNone
    let entered ← termCtl .takeHanded
    discard <| termCtl .leave
    let took ← termCtl .takeHanded
    -- The screen is the one taken; left and entered here, it refuses again.
    discard <| termCtl .leave
    if (← termCtl (.enter .buttons)) != 0 then return 3
    discard <| termCtl .handOver
    let again ← termCtl .takeHanded
    unless again == 1 do return 7
    unless still do return 4
    IO.print s!"handed {put} env {without} {same} dropped {dropped} exec {e} entered {entered} took {took} {← handedGone}."
    (← IO.getStdout).flush
    discard <| termCtl .leave
    return 0
  | ["term-no-mouse"] =>
    if (← termEnter (mouse := false)) != 0 then return 3
    IO.print "inside"
    (← IO.getStdout).flush
    discard <| termCtl .leave
    return 0
  | ["term-motion"] =>
    if (← termEnter (motion := true)) != 0 then return 3
    IO.print "inside"
    (← IO.getStdout).flush
    discard <| termCtl .leave
    return 0
  | ["term-motion-no-mouse"] =>
    if (← termEnter (mouse := false) (motion := true)) != 0 then return 3
    discard <| termCtl .leave
    return 0
  | ["term-motion-signal"] =>
    discard <| termCtl .installHandlers
    if (← termEnter (motion := true)) != 0 then return 3
    discard <| IO.Process.output { cmd := "kill", args := #["-TERM", toString (← IO.Process.getPID)] }
    outlive
    return 0
  | ["term-dispositions"] =>
    defaultSignals
    IO.print s!"before 18 {← disposition 18} 19 {← disposition 19}\n"
    discard <| termCtl .installHandlers
    IO.print s!"1001 18 {← disposition 18} 19 {← disposition 19} 15 {← disposition 15}\n"
    defaultSignals
    IO.print s!"defaultSignals 18 {← disposition 18} 19 {← disposition 19}\n"
    return 0
  | ["term-blocked"] =>
    -- Every signal `execResume` blocks but SIGTERM (15), which stays as found.
    let block : List UInt32 := [1, 2, 3, 13, 14, 24, 25, 26, 27, 30, 31]
    for sig in block do
      if ← blockSignal sig then return 2
    let mask : IO (List Bool) := (List.range 31).mapM fun n => blocked (n + 1).toUInt32
    let before ← mask
    let all ← block.allM blocked
    discard <| termCtl .installHandlers
    IO.println s!"blocked {all}, same {(← mask) == before}, usr1 {← disposition 30}, term {← disposition 15}"
    return 0
  | ["term-ignored"] =>
    discard <| termCtl .installHandlers
    let (r, w) ← Posix.pipe
    close r
    let e ← writeAll w (bytes "x")
    close w
    IO.print s!"{e} 1 {← disposition 1} 2 {← disposition 2} 3 {← disposition 3} 13 {← disposition 13} 15 {← disposition 15}\n"
    (← IO.getStdout).flush
    discard <| waitpid (← spawn #["/bin/sh", "-c",
      "kill -s HUP $$; kill -s INT $$; kill -s QUIT $$; echo survived"])
    defaultPipe
    discard <| termCtl .installHandlers
    IO.println s!"13 {← disposition 13}"
    return 0
  | ["term-read-other", size] =>
    -- A terminal at stdin that is not the controlling one, read `size` bytes at a time.
    let some size := size.toNat? | return 2
    let n := size.toUSize
    let a ← termRead n
    IO.print (if ← controlling () then "controlling" else "ready")
    (← IO.getStdout).flush
    let kq ← newKq
    setupKq kq
    discard <| kqWait kq false
    let b ← termRead n
    let c ← termRead n
    IO.print s!"{sayRead a}, {sayRead b}, {sayRead c}."
    (← IO.getStdout).flush
    return 0
  | ["watch-stdin"] => watchStdin
  | ["continued"] =>
    let kq ← newKq
    setupKq kq
    if (← kill (← IO.Process.getPID).toInt32 19) != 0 then return 3
    -- A kqueue records a signal as it is sent, so a look finds it.
    let ev ← kqWait kq true
    unless ev == .ok { continued := true } do IO.println s!"{repr ev}"; return 4
    return 0
  | ["term-read-no-tty"] =>
    let a ← termRead 16
    let b ← termRead 0
    IO.println s!"{sayRead a} {sayRead b}"
    return 0
  | ["term-job", mode] =>
    if mode == "peek" || mode == "plain" then termJob (mode == "peek") else handJob mode
  | ["--resume"] => resumed
  | ["mask"] =>
    let held ← [1, 2, 3, 13, 14, 15, 24, 25, 26, 27, 30, 31].filterM fun s => blocked s
    report s!"mask {held}"
    return 0
  | ["term-signal"] =>
    discard <| termCtl .installHandlers
    if (← termCtl (.enter .buttons)) != 0 then return 3
    discard <| IO.Process.output { cmd := "kill", args := #["-TERM", toString (← IO.Process.getPID)] }
    outlive
    return 0
  | ["suite"] =>
  watchdogSection "making the temporary directory"
  startWatchdog deadlineSeconds
  let t : T := { bad := ← IO.mkRef 0 }
  let dir ← IO.FS.createTempDir
  try
    let sections : List (String × IO Unit) :=
      [("watchdogEnds", watchdogEnds t),
       ("supervisorEnds", supervisorEnds t),
       ("fds", fds t dir),
       ("fileAt", fileAt t dir),
("hugeReads", hugeReads t dir),
       ("pathReads", pathReads t dir),
       ("sizeHints", sizeHints t dir),
       ("appends", appends t dir),
       ("refusals", refusals t dir),
       ("pty", pty t),
       ("cttyHelper", cttyHelper t dir),
       ("inherited", inherited t dir),
       ("kept", kept t dir),
       ("records", records t dir),
       ("recordBarrier", recordBarrier t dir),
       ("execAcknowledged", execAcknowledged t dir),
       ("spawnLocking", spawnLocking t dir),
       ("locks", locks t dir),
       ("kq", kq t dir),
       ("exits", exits t),
       ("exitWaits", exitWaits t),
       ("hiddenParts", hiddenParts t),
       ("sessions", sessions t),
       ("sessionLeaders", sessionLeaders t),
       ("pidVersions", pidVersions t),
       ("killFaults", killFaults t),
       ("setuidMember", setuidMember t),
       ("identities", identities t),
       ("spawnRecords", spawnRecords t),
       ("kqView", kqView t dir),
       ("fdWatches", fdWatches t dir),
       ("pathWatches", pathWatches t dir),
       ("starts", starts t),
       ("processes", processes t),
       ("pidNumbers", pidNumbers t),
       ("execRefusals", execRefusals t),
       ("auditTokens", auditTokens t),
       ("signals", signals t),
       ("spawns", spawns t dir),
       ("spawnCwd", spawnCwd t dir),
       ("spawnSignals", spawnSignals t dir),
       ("spawnPathErrors", spawnPathErrors t dir),
       ("spawnEdges", spawnEdges t dir),
       ("drains", drains t),
       ("onces", onces t),
       ("interruptedWaits", interruptedWaits t dir),
       ("terminalPaths", terminalPaths t dir),
       ("unreaped", unreaped t),
       ("traced", traced t),
       ("term", term t),
       ("termStops", termStops t),
       ("termThreads", termThreads t)]
    for (name, run) in sections do
      watchdogSection name
      run
  finally
    watchdogSection "removing the temporary directory"
    IO.FS.removeDirAll dir
  return (min (← t.bad.get) 255).toUInt32
  -- `lake test`, also with the argument `.rr2/check` gives.
  | _ => supervise "suite"
