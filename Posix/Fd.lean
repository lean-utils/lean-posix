/-!
# File descriptors

A file descriptor is a `UInt32`; a failure comes back as an errno where a
binding's doc comment says so.
The C is `c/fd.c`, which takes `struct stat`, `struct timeval` and every constant
from the SDK's headers.

A path with a NUL byte is refused by every binding here that takes one, with
nothing opened or changed: libc would end it there and act on another path. Each
says what comes back.
-/

namespace Posix

/-- Makes `to` a copy of `from_` (`dup2`), closing what `to` held, without a word
of that close's failure. The copy is not close-on-exec, so a child inherits it
unless its spawn leaves it out (`trySpawn`'s `keep`); when the two are one open
descriptor nothing changes, close-on-exec included. Or
the errno: EBADF (9) when `from_` is not open, or `to` is no number this process
may have (at or above its limit of descriptors), `to` left as it was; EINTR (4),
which dup(2) lists too, is not retried. -/
@[extern "lean_posix_dup2"]
opaque dup2 (from_ to : UInt32) : IO (Except UInt32 Unit)

/-- A copy of `fd` at the lowest free number (0, 1 or 2 when one of those is
closed), close-on-exec from the call that makes it (`fcntl`'s F_DUPFD_CLOEXEC):
no program a child executes has it, not even a child another thread starts while
this runs, unless the copy is given to it. Or the errno, with no copy made: EBADF
(9) when `fd` is not open, EMFILE (24) when this process has no descriptor
left. -/
@[extern "lean_posix_dup_private"]
opaque dupPrivate (fd : UInt32) : IO (Except UInt32 UInt32)

@[extern "lean_posix_close"]
opaque close (fd : UInt32) : IO Unit

/-- At most `n` bytes, past any EINTR; none at the end of the input, or on an error
(the one a closed terminal gives too). One `read`, which asks for at most 2^31-1
bytes (macOS refuses more at once): a larger `n` gives no more than that, so a
caller that wants all of what is there checks the length and reads again. All `n`
bytes, at most 2^31-1, are allocated before the read, however few there are to
read, and the array given back keeps that room: when there is no memory for them
the process ends. -/
@[extern "lean_posix_read"]
opaque read (fd : UInt32) (n : USize) : IO ByteArray

/-- At most `n` bytes of `path` from `offset`; none past its end (any `offset` of
2^63-1, the largest `off_t`, or above is past it), with no file, or for a `path`
with a NUL byte, or on an error. The file is opened and closed again, so nothing
stays open between reads, and a `pread` that EINTR interrupts is made again. The
open is non-blocking (O_NONBLOCK): it does not wait for a FIFO's writer, and the
`pread` of a FIFO fails, with a writer or without one. So does that of a terminal's
device; another device whose read would wait may fail it instead, which gives none
too.

A regular file is read with as many `pread`s as it takes, until one gives
nothing or fails, or `n` bytes are there: a short `pread` is not the end, and the
size is no bound, so a file system whose file holds more than its size says still
gives up to `n` bytes. A `pread` that fails after some bytes were read gives those
bytes. The result is no snapshot: a file that grows during the read gives up to
`n` bytes, and one written meanwhile may give old and new bytes together.

The size `fstat` gives after the open is only a hint for the room allocated: first
what that size says is past `offset`, or 4096 when that is more, but never above
`n`; then twice the room, up to `n`, each time the file holds more than the room.
The array given back keeps the room (an empty one after a first `pread` that
failed has none). Of a directory or a FIFO, and from an `offset` of 2^63-1 or
above, no bytes are allocated. Anything else, such as a device, gets
one `pread`, since a second could wait, with all `n` bytes allocated before it, as
`read` says.

At most 2^31-1 bytes are given in all (macOS refuses a longer read): when more are
wanted and there, the result holds that many, so a caller that takes it for all
`n` bytes, or all the file holds past `offset`, checks its length. -/
@[extern "lean_posix_read_at"]
opaque readAt (path : @& String) (offset : UInt64) (n : USize) : IO ByteArray

/-- A file as `readFileAt` found it: its device and inode, its size (as
`readFileAt` says) and the bytes read from it, all from one open descriptor. -/
structure FileAt where
  dev : UInt32
  ino : UInt64
  size : UInt64
  bytes : ByteArray

/-- macOS's ENOENT: no file at the path. -/
def noSuchFile : UInt32 := 2

@[extern "lean_posix_read_file_at_raw"]
private opaque readFileAtRaw (path : @& String) (offset : UInt64) (n : USize) :
    IO (Except UInt32 (UInt32 × UInt64 × UInt64 × ByteArray))

/-- Opens `path` once (no child inherits the descriptor), `fstat`s that descriptor
for the file's device, inode and size, `pread`s at most `n` bytes from `offset` on
it and closes it, so all four are of the one file the open found, even when the
path is renamed over or the file truncated meanwhile. Bytes past the end are none,
from any `offset` of 2^63-1, the largest `off_t`, or above included. The open is
non-blocking (O_NONBLOCK), so it does not wait for a FIFO's writer, and a `pread`
that EINTR interrupts is made again.

A regular file is read as `readAt` says: until a `pread` gives nothing or fails,
or `n` bytes are there, its size only a hint for the room allocated, a failure
after some bytes giving those bytes. `size` is the one `fstat` gave just before
the read, raised to `offset` plus the length of `bytes` when `bytes` is not empty
and reaches past it: so `offset + bytes.size ≤ size` whenever `bytes` is not
empty, and an `offset` past the end of a file truncated before the `fstat` shows
`size < offset`.
The result is no snapshot: a file that grows during the read gives up to `n`
bytes, one that shrinks may give fewer and leave `size` above what is there, and
one written meanwhile may give old and new bytes together.

Of a directory or a FIFO, and from those offsets of 2^63-1 or above, no bytes are
allocated; anything else, such as a device, gets one `pread`, with all `n`, at
most 2^31-1, allocated before it, as `read` says. At most 2^31-1 bytes are given
in all (macOS refuses a longer read): when more are wanted and there, `bytes`
holds that many, so a caller that takes them for all `n` bytes, or all the file
holds from `offset`, checks their length.

Else, with no byte read, the errno of the open, `fstat` or `pread`: `noSuchFile`
when nothing is at `path`,
EISDIR (21) for a directory, at any `offset`; ESPIPE (29) for a FIFO, with a
writer or without one; ENXIO (6) from the `pread` of a terminal's device; EAGAIN
(35) is what another device whose read would wait may give; or EINVAL (22),
nothing opened, for a `path` with a NUL byte. -/
def readFileAt (path : System.FilePath) (offset : UInt64) (n : USize) :
    IO (Except UInt32 FileAt) := do
  return (← readFileAtRaw path.toString offset n).map fun (dev, ino, size, bytes) =>
    { dev, ino, size, bytes }

@[extern "lean_posix_append_line"]
private opaque appendLineRaw (path : @& String) (bytes : @& ByteArray) : IO (Except UInt32 Bool)

/-- Appends `bytes` to the regular file at `path` so that they start a line of
their own, all on one descriptor: opens it once (read and append, made with mode
0666 less the umask when missing, no child inherits it), `fstat`s it, `pread`s its
last byte when it is not empty, and writes a newline first when that byte is not
one (the file ended in a cut line), then `bytes`, as one buffer, past any EINTR
and short write; then closes it. The check and the write are of the one file the
open found, even when the path is renamed over meanwhile; whoever replaces the
file holds the caller's lock while doing so for the append to reach the new one.
The caller ends `bytes` with its own newline. `.ok true` when a newline was put
before `bytes`, `.ok false` when none was, and for empty `bytes`, which open
nothing. A `path` with a NUL byte is EINVAL (22), nothing opened, for empty
`bytes` too. Else the errno of the open, `fstat`, `pread`, write or close: EFTYPE (79) for
what is not a regular file (EISDIR, 21, for a directory, from the open); EIO when
the file shrank between the `fstat` and the `pread`. A write that fails part-way
leaves what it wrote, a cut line that the next `appendLine` ends with its newline.
Several writers' appends are whole lines only under a lock they share: `O_APPEND`
makes each write land at the end, but a short write's rest is another write. -/
def appendLine (path : System.FilePath) (bytes : ByteArray) : IO (Except UInt32 Bool) :=
  appendLineRaw path.toString bytes

/-- Sets `fd` non-blocking, or with `on := false` blocking: sets or clears
O_NONBLOCK in one `ioctl` (FIONBIO), which changes no other flag. The flag is
the open file description's, not the descriptor's: every copy of `fd` shares it,
those a child inherited too (a terminal's stdin, stdout and stderr are often one
open file description, so after setting it on one a write to the others may give
EAGAIN, or take only a part, instead of waiting). XNU does not order this against another's `fcntl`
F_SETFL of the same open file, which may then leave either value. Or the errno:
EBADF (9) when `fd` is not open; ENOTTY (25) when what it names does not take
the `ioctl`, a kqueue for one. That error does not mean that nothing changed: XNU
sets or clears the flag before it asks the object (a kqueue's is changed, seen on
macOS 27.2). -/
@[extern "lean_posix_set_nonblocking"]
opaque setNonblocking (fd : UInt32) (on : Bool) : IO (Except UInt32 Unit)

/-- One `read` of at most `n` bytes from `fd`, retried only past EINTR: the bytes
it gave, which may be fewer than `n`. None is a `read` that returned 0: the end of
a file, a pipe whose writers have all closed, a pty's master whose slave is
closed, a terminal's end-of-file character, or an `n` of 0 (the `read` is still
made); a later one may give more. Waits as `read(2)` does for a blocking
descriptor. Or the errno: EAGAIN (35) when `fd` is non-blocking and nothing is
there, EBADF (9) when it is not open for reading, or another of `read(2)`'s. All
`n` bytes are allocated before the read, as `read` says, and the array given back
keeps that room; an `n` above 2^31-1, which macOS refuses, is EINVAL (22), with
nothing allocated and no read made, whatever `fd` is. -/
@[extern "lean_posix_read_once"]
opaque readOnce (fd : UInt32) (n : USize) : IO (Except UInt32 ByteArray)

@[extern "lean_posix_write_once"]
private opaque writeOnceRaw (fd : UInt32) (bytes : @& ByteArray) (offset : USize) :
    IO (Except UInt32 UInt32)

/-- One `write` to `fd` of `bytes` from `offset` to their end, at most 2^31-1 of
them (macOS refuses more at once), retried only past EINTR: how many it took,
which may be fewer, the rest then being the caller's to write from `offset` plus
that. With `offset` at the end it writes no byte, but the `write` is still made
and its failure given. Waits as `write(2)` does for a blocking descriptor. Or the
errno: EAGAIN (35) when `fd` is non-blocking and takes nothing now; EPIPE (32)
when a pipe's readers have all closed, as long as SIGPIPE is ignored, as Lean
leaves it (else the signal comes first, and by default ends the process); EBADF
(9) when `fd` is not open for writing; EINVAL (22), no write made, for an
`offset` past the end; or another of `write(2)`'s. `writeAll` writes every
byte. -/
def writeOnce (fd : UInt32) (bytes : @& ByteArray) (offset : USize := 0) :
    IO (Except UInt32 USize) := do
  return (← writeOnceRaw fd bytes offset).map (·.toUSize)

/-- Opens `path` for reading and writing, non-blocking, without making a terminal
the process's controlling one, and close-on-exec from the open
(O_RDWR|O_NOCTTY|O_NONBLOCK|O_CLOEXEC), so no program a child executes has the
descriptor unless it is given to it: made for a terminal's device. It creates
nothing. The descriptor is the lowest free number (0, 1 or 2 when one of those is
closed) and the caller's to close. Or the errno, nothing left open: EINVAL (22)
for a `path` with a NUL byte; `noSuchFile` when nothing is there; EISDIR (21) for
a directory; EMFILE (24) when this process has no descriptor left; or another of
`open(2)`'s, EINTR (4) included, which is not retried. -/
@[extern "lean_posix_open_nonblocking"]
opaque openNonblocking (path : @& String) : IO (Except UInt32 UInt32)

/-- What the pipe at `fd` holds now: it asks FIONREAD how many bytes
are there and reads at most that many, in one `read`, retried past EINTR, so it
never waits for a writer while nothing else reads the pipe. Another reader that
takes some of them in between leaves it fewer, or bytes written after the look in
their place; one that takes them all leaves the
`read` of a blocking descriptor waiting until more is written or every writer has
closed (a non-blocking one gives none). The descriptor's flags, which others may
share, are never changed. An empty result is not the end of the input: it is also
what an empty pipe with writers, and an error, give.
FIONREAD says 0 for a pty's master on macOS: for pipes only. -/
@[extern "lean_posix_drain_now"]
opaque drainNow (fd : UInt32) : IO ByteArray

/-- The descriptor under a Lean handle, a C `FILE*`. Reading it skips the handle's
buffer, so nothing may read through the handle as well. The descriptor is the
handle's: it is closed when the handle's last reference goes, so keep the handle. -/
@[extern "lean_posix_handle_fd"]
opaque handleFd (h : @& IO.FS.Handle) : IO UInt32

@[extern "lean_posix_isatty"]
opaque isatty (fd : UInt32) : IO Bool

/-- What an errno means, as libc says it; for a number libc does not know, a text
"Unknown error: N", N that number read as a signed 32-bit integer. The text is the
call's own (`strerror_r`): no other thread's call changes it. -/
@[extern "lean_posix_strerror"]
opaque strerror (errno : UInt32) : IO String

/-- Sets the access and modification times of the file at `path` to `ms`
milliseconds since the epoch (`utimes`): 0, or the errno; EINVAL (22), no file's
times set, for a `path` with a NUL byte. -/
@[extern "lean_posix_set_times"]
opaque setTimes (path : @& String) (ms : UInt64) : IO UInt32

end Posix
