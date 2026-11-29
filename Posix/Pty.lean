/-!
# Terminals: a pty, a controlling terminal, the window size

The C is `c/pty.c`, which takes `struct termios`, `struct winsize` and every
constant from the SDK's headers.
-/

namespace Posix

/-- `openPty`'s result, encoded: the master and the slave, or 0x80000000 or-ed
with the errno and 0. A descriptor is a nonnegative `int`, so its high bit is
clear. -/
@[extern "lean_posix_open_pty"]
private opaque openPtyRaw : IO (UInt32 × UInt32)

/-- A raw terminal, so it neither turns \n into \r\n nor echoes: the master
and the slave, which no child inherits. The raw mode is `cfmakeraw`'s, applied
to the new slave's own attributes: the speeds, the control characters (but VMIN,
1, and VTIME, 0) and every flag `cfmakeraw` leaves are the system's for a new
terminal, so a child that turns ICANON back on has its end-of-file and erase
characters, and one that turns ISIG back on its interrupt character.

Both are close-on-exec from the moment they are opened: no program a child
executes has either open, not even a child another thread starts while `openPty`
runs or before the caller closes the slave (a forked child holds them only until
its exec), so the master sees the end of the slave once the caller has closed its copies and the children it gave the
slave are gone. To give a child the slave, make it the child's 0, 1 or 2
(`spawn ... s s s` for a slave above 2, or a `dup2` onto another number, which
leaves the copy without close-on-exec). A slave that is 0, 1 or 2 (stdio closed
before `openPty`) `trySpawn` refuses, throwing: open the three before `openPty`,
or give `spawn` a copy above 2, made by calling `dupPrivate` on the slave until
the copy is above 2, with the lower copies held until then and closed after.
`loginTty` in a forked child dup2s it onto 0, 1 and 2, so such a slave stays
close-on-exec at its own number.
Or the errno of the step that failed when no pty can be had (EMFILE, 24, when
this process has no descriptor left), with nothing left open.

The steps are `openpty`'s, but the master is opened by `posix_openpt` with
O_CLOEXEC, which POSIX.1-2024 specifies for it, and the slave by `open` with
O_CLOEXEC, rather than made close-on-exec by a later `fcntl`. macOS's
grantpt(3) lists only O_RDWR and O_NOCTTY and returns EINVAL for "an invalid mode bit", so a system that refused O_CLOEXEC
would make `openPty` fail rather than hand out a master a program inherits.
`lake test` checks that a child's program has neither. -/
def openPty : IO (Except UInt32 (UInt32 × UInt32)) := do
  let (m, s) ← openPtyRaw
  return if m &&& 0x80000000 == 0 then .ok (m, s) else .error (m &&& 0x7fffffff)

/-- The path of the terminal at `fd` (`ttyname_r`), as it was looked up at the
call: once the terminal is gone the system may give the name to another. Or the
errno: ENOTTY (25) when `fd` is no terminal (a pipe, `/dev/null`), EBADF (9) when
it is not open, ERANGE (34) for a pty's master, which `ttyname_r` does not name
(macOS 27.2; `openPty`'s slave has a name), or another of `ttyname_r`'s. -/
@[extern "lean_posix_tty_name"]
opaque ttyName (fd : UInt32) : IO (Except UInt32 String)

/-- `loginTty`'s result, encoded: 0, or 0x80000000 or-ed with the errno. -/
@[extern "lean_posix_login_tty"]
private opaque loginTtyRaw (fd : UInt32) : IO UInt32

/-- A new session with `fd`, a terminal, as its controlling terminal and stdio
(`fd` itself is closed when it is above 2), or the errno when `fd` cannot be made
the controlling terminal: ENOTTY (25) when it is no terminal, EBADF (9) when it is
not open. The new session is made first, so after a failure this process may lead
one without a controlling terminal. For a child before it executes its command. -/
def loginTty (fd : UInt32) : IO (Except UInt32 Unit) := do
  let r ← loginTtyRaw fd
  return if r == 0 then .ok () else .error (r &&& 0x7fffffff)

/-- The rows and columns of the terminal at stdout, or 24 by 80 when it does not
say. -/
@[extern "lean_posix_win_size"]
opaque winSize : IO (UInt32 × UInt32)

/-- `winSizeOf`'s result, encoded: rows in bits 16 to 31 and columns in bits 0 to
15, or the high bit or-ed with the errno. -/
@[extern "lean_posix_win_size_raw"]
private opaque winSizeRaw (fd : UInt32) : IO UInt64

/-- The rows and columns of the terminal at `fd`, as it says them (0 by 0 when
nobody has set them, as on a new pty); or the errno: ENOTTY (25) when `fd` is no
terminal (a pipe, a file), EBADF (9) when it is not open. For a program whose
stdout is a pipe and whose stderr is a terminal, `winSizeOf 2`. -/
def winSizeOf (fd : UInt32) : IO (Except UInt32 (UInt32 × UInt32)) := do
  let r ← winSizeRaw fd
  return if r &&& ((1 : UInt64) <<< 63) == 0 then .ok (((r >>> 16) &&& 0xffff).toUInt32, (r &&& 0xffff).toUInt32)
    else .error (r &&& 0xffffffff).toUInt32

/-- Sets the size of the terminal at `fd`, a pty's master or slave, to `rows` by
`cols`, which sends SIGWINCH to the foreground process group of the session it
controls: 0, or the errno: EINVAL (22), the size left as it was, for `rows` or
`cols` above 65535, which the terminal cannot hold. -/
@[extern "lean_posix_set_win_size"]
opaque setWinSize (fd rows cols : UInt32) : IO UInt32

end Posix
