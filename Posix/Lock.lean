/-!
# Locks and links

Exclusive `flock`s, and a hard link that fails on a taken name, so writers that
race never share a file, and a lock handed to the next program this process
executes. The C is `c/lock.c`, which takes `struct stat` and every constant from
the SDK's headers.

A path with a NUL byte is refused by every binding here with EINVAL (22), nothing
opened, locked or linked: libc would end it there and act on another path.
-/

namespace Posix

/-- `lockFile`'s result, encoded: the descriptor, or 0x80000000 or-ed with the
errno. A descriptor is a nonnegative `int`, so its high bit is clear. -/
private def ofFdRaw (r : UInt32) : Except UInt32 UInt32 :=
  if r &&& 0x80000000 == 0 then .ok r else .error (r &&& 0x7fffffff)

/-- Opens `path` (created if missing, mode 0644), which no child inherits, and
locks it: the descriptor, or the errno with the high bit set. Blocking (`block`
nonzero), it waits past EINTR until no other holder is left. -/
@[extern "lean_posix_lock_raw"]
private opaque lockRaw (path : @& String) (block : UInt8) : IO UInt32

/-- macOS's EWOULDBLOCK: another open file holds the lock. -/
def lockHeld : UInt32 := 35

/-- An exclusive `flock` on the file `path`, created if missing: its descriptor, or
the errno, `lockHeld` when another holds it and `block` is false, EINVAL (22) for a
`path` with a NUL byte. The lock is held
until `unlock` or the process's end, whichever comes first, as only this
descriptor holds it. -/
def lockFile (path : System.FilePath) (block : Bool) : IO (Except UInt32 UInt32) := do
  return ofFdRaw (← lockRaw path.toString (if block then 1 else 0))

/-- What `lockHanded` gives when the descriptor is open on another file than the
path names: above every errno. -/
def lockElsewhere : UInt32 := 0x10000

@[extern "lean_posix_lock_handed_raw"]
private opaque lockHandedRaw (path : @& String) (fd : UInt32) : IO UInt32

/-- Takes over the lock of the file `path` that the program this process was before
an exec handed it on the descriptor `fd` (one without close-on-exec, which the exec
kept open, and with it its open file and that file's `flock`, so the lock is never
let go of): `fd` once it is open on the file `path` names now (the same device and
inode) and holds its exclusive `flock`, asked for again without waiting, which the
open file that holds it is granted at once; `fd` is then closed on exec again, so
no child inherits it, and holds the lock as one `lockFile` gave. Else the errno
(EINVAL for a `path` with a NUL byte, whatever `fd` is; EBADF when `fd` is not
open, ENOENT when `path` is not there), `lockHeld` when
another open file holds the lock, or `lockElsewhere` when `fd` is open on another
file; `fd` is then left as it was. An `fd` open on `path` that holds no lock takes
it when no other holds it. -/
def lockHanded (path : System.FilePath) (fd : UInt32) : IO (Except UInt32 UInt32) := do
  let r ← lockHandedRaw path.toString fd
  return if r == 0 then .ok fd else .error r

/-- `lockDir`'s result, encoded as `lockRaw`'s. -/
@[extern "lean_posix_lock_dir"]
private opaque lockDirRaw (path : @& String) : IO UInt32

/-- Lets go of a lock `lockFile` took. -/
@[extern "lean_posix_unlock"]
opaque unlock (fd : UInt32) : IO Unit

/-- An exclusive `flock` on the directory `path`, waited for past EINTR (a caught
signal whose handler lacks SA_RESTART) until no other holder is left, and held
until the process ends; no child inherits it. Its descriptor, or the errno when it
cannot be had: ENOENT (2) when `path` is not there, ENOTDIR (20) when it is no
directory, EINVAL (22) for a `path` with a NUL byte. -/
def lockDir (path : @& String) : IO (Except UInt32 UInt32) :=
  ofFdRaw <$> lockDirRaw path

/-- A hard link `to` of `from`: 0, or the errno, EEXIST (17) when `to` is taken,
EINVAL (22) when either holds a NUL byte. -/
@[extern "lean_posix_link"]
opaque link (from_ to : @& String) : IO UInt32

end Posix
