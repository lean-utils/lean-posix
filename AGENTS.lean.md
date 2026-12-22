<!-- AGENTS.lean.md version: 1.58.0 -->

# Lean rules

The rules that hold in every Lean repository. This file is copied verbatim
from agent-kit and changed only there; a repository's own rules go in its
`AGENTS.project.md`. It shares the version number of the policy
(`AGENTS.md`).

## State machine with proved invariants — IO shell unverified

Scope: the rules of this section about a lifecycle (its `State`, `Input`,
`Out`, `step`, invariant and shell) hold where code has a lifecycle fed by more
than one source; those about values, types and theorems hold in all code.

What "proved invariants" means here: `init_good` and `step_good` establish an
inductive safety invariant of the `step` that runs. They prove neither
refinement against a separate specification nor liveness, and the IO shell is
unverified.

- Model state as a function over sums and products, not as a diagram. A
  lifecycle is a sum type: one phase at a time, each constructor carrying only
  the data valid in that phase. Decisions are a pure, total
  `step : State → Input → State × Array Out`; effects are done by a thin IO
  shell that feeds inputs to `step` and performs its outputs. Keep the
  explicit `State` type. Inputs are applied one at a time, in one order: each
  `step` takes the state the one before it returned. The next input need not
  wait for earlier outputs to be performed; outputs are performed in the order
  `step` returned them, across calls too, unless a comment where they are
  performed says why another order or an overlap is harmless.
- Lean refuses a `match` that forgets a case; a catch-all forgets none, so it
  hides a new one. In `step`, `match` on the constructors of the state and of
  the input by name, with no `| _ =>` wildcard and no variable that catches the
  remaining cases, so that a new constructor breaks the build. A phase's
  `| _ => (s, #[])` over inputs is such a wildcard: name the inputs it ignores.
  `step` may hand the input to a function of its phase, which then matches it by
  name. The exception: a terminal phase may absorb every input on purpose, with
  a theorem that says so; there a new input constructor is absorbed like the
  rest and does not break the build.
- Count the values of a type: a sum adds, a product multiplies. A phase flag
  next to `Option`s has more values than there are legal states, and a theorem
  must then show that `step` never produces the others; as a sum no other value
  exists, so there is nothing to show. The example (its `Phase` is the `State`)
  goes from the wrong model to a sum, a total `step` with a function for each
  phase that is not terminal, the invariant for what the types do not say, and
  the absorption theorem of one of its two terminal phases
  (`finished_absorbs`):

```lean
-- wrong: a bag of flags and Options; `done` with `error`, `bytes` without `started`
structure DownloadBag where
  started : Bool
  bytes   : Option Nat
  error   : Option String
  done    : Bool

-- right: each phase holds exactly its own data
inductive Phase where
  | idle
  | running  (received : Nat)
  | failed   (reason : String)
  | finished (total : Nat)
  deriving DecidableEq

inductive Input where
  | start
  | chunk (n : Nat)
  | error (reason : String)
  | done
  deriving DecidableEq

inductive Out where
  | begin
  | report (received : Nat)
  deriving DecidableEq

def cap : Nat := 100

def stepIdle : Input → Phase × Array Out
  | .start => (.running 0, #[.begin])
  | .chunk _ | .error _ | .done => (.idle, #[])

def stepRunning (received : Nat) : Input → Phase × Array Out
  | .chunk n =>
    let r := min cap (received + n)
    (.running r, #[.report r])
  | .done => (.finished received, #[])
  | .error e => (.failed e, #[])
  | .start => (.running received, #[])

/-- Total and pure: every phase and input is decided, nothing reads a clock or
raises an error. The two terminal phases absorb every input, on purpose. -/
def step : Phase → Input → Phase × Array Out
  | .idle, i => stepIdle i
  | .running r, i => stepRunning r i
  | .failed e, _ => (.failed e, #[])
  | .finished t, _ => (.finished t, #[])

/-- What the types do not say: a running download never passes `cap`. -/
def Good : Phase → Prop
  | .running r => r ≤ cap
  | _ => True

theorem init_good : Good .idle := trivial

theorem step_good (s : Phase) (i : Input) (h : Good s) : Good (step s i).1 := by
  cases s with
  | idle => cases i <;> simp [step, stepIdle, Good]
  | running r =>
    cases i <;> simp [step, stepRunning, Good] at * <;> omega
  | failed e => simp [step, Good]
  | finished t => simp [step, Good]

/-- Absorbing: once finished, no input changes the phase or emits anything. -/
theorem finished_absorbs (t : Nat) (i : Input) :
    step (.finished t) i = (.finished t, #[]) := rfl
```

- The same holds for any value that is one of several kinds, and for
  arguments: an inductive instead of a numeric code or a bit in a mask, an
  `Except` or a structure instead of a high bit or a "large number" the caller
  must decode, the raw encoding private to the module that decodes it.
- Outputs and reasons are sums too, put into words in one place.
- `step` is total and pure: no `partial`, `unsafe`, `sorry`, `native_decide`
  or new axiom in the model, and no `@[implemented_by]` or `@[extern]` on the
  model's own declarations: the compiled program runs the replacement, which no
  theorem is about.
- No hidden partiality in the model or in what a theorem is about: no `!`
  function that can fail (`a[i]!`, `.get!`, `head!`), no `panic!` or
  `unreachable!`; a failure yields a default value, and a theorem then holds
  about that value. Use `a[i]` with the bound proved, or `a[i]?` with a
  `match`. `Nat` subtraction stops at zero (`3 - 5 = 0`) and division by zero
  gives zero: use them where a guard or a proof excludes that case, or say that
  zero is meant.
- `State`, `Input` and `Out` are first-order (no field, at any depth, holds a
  function, a `Thunk`, a `Task` or an `IO` action) and derive `DecidableEq`
  (an instance written by hand where the deriving handler fails, as on some
  nested inductives). The shell turns an input payload that has none
  (`IO.Error`) into one that has; `State` and `Out` use only field types that
  have one (not `Std.HashMap`).
- Failure of the shell's own I/O and the passing of time are inputs, so their
  outcome is a case of `step` that a theorem can hold. `step` never reads a
  clock: deadlines are data in the state, and the shell passes `now` in an
  input (a `tick`).
- Parse text and other input from outside once, at the edge, into a narrow
  type, with one function back to text; past that point no code looks at the
  text again.
- A guarantee goes into the type when the type can say it plainly: what cannot
  be built needs no check later. Narrow by structure (a sum, a smaller type)
  wherever that says it. Where narrowing means carrying a proof (a `Fin`, a
  subtype, a proof field), carry it when it is proved once, where the value is
  built, and the value is used many times; where the value is rebuilt or
  transformed often, so that each operation proves again or converts, keep the
  plain type and state a theorem next to the function: a relation between
  values, a property of a function (a parser never produces some value), an
  order over time. Removing or restating a theorem that a narrower type makes
  redundant is a change of statement (the bullet "Never weaken a theorem"
  below). A contract kept only in a docstring is a candidate for a type or a
  theorem. Changing a public type to carry an invariant changes every consumer's
  contract: it is a change of its own, never made in passing.
- Never weaken a theorem, or a definition it rests on, merely to make a proof
  pass: a statement is a check under Rule 4 of the policy (`AGENTS.md`), so it
  changes only as Rule 4 lets a test change (it was wrong, with the evidence,
  or an approved change replaces it), and every change of a statement is listed
  in the Change Summary.
- A proof is erased from the compiled program, and a proof of `a ∨ b` or
  `∃ x, p x` cannot be taken apart to compute data: code that must branch on a
  proposition takes a `Decidable` instance, and a function whose caller must
  branch returns data (a `Bool`, a sum, a subtype).
- Inspect what a trust-sensitive guarantee rests on with `#print axioms`:
  `sorry` shows as `sorryAx`, `native_decide` as an extra axiom (named after it
  on nightly-2026-11-19). It does not show `@[implemented_by]` or `@[extern]`.
- A value the type rules out needs no rejection test. An arrow between two
  legal states that must not be taken is not ruled out by the type: it needs a
  theorem or a test.
- What the types still allow and `step` never reaches is excluded by an
  invariant `Good`, with `init_good : Good init` and
  `step_good : Good s → Good (step s i).1` (not named `Inv`, which Lean's core
  already declares).
- Theorems are about the `step` that runs. Write no second relation of allowed
  transitions beside it: it can drift from the function that runs.
- A theorem's docstring says in words what it guarantees and what it assumes
  about the OS and the shell; where a guarantee needs the world, the statement
  takes the world's part as hypotheses. The build checks that a proof proves
  its statement, not what the statement means. Tests cover what neither the
  types nor the proofs reach (IO, real processes, the terminal, foreign code)
  and that the model reaches its states and the theorems' premises can hold,
  so no theorem holds vacuously.
- A guard is a decidable `if` or `match`: branches are tried in order, so two
  never both apply, and a total function leaves no gap.
- For concurrency, theorems range over all input lists and tests cover the
  real races: types give no scheduling.
- No lifecycle machinery for linear, single-owner or ephemeral code (UI drag or
  pointer state), nor for the parsing at the I/O boundary itself: a plain
  function or enum is enough there, and what a parser returns is the narrow
  type above.

## Proofs and checks

- A property of a pure function that holds for every input and can be stated
  as a theorem is proved, not tested. A theorem replaces a check only where it
  says at least as much: it is about the definition the program runs (neither
  it nor any definition of the project it calls, directly or indirectly, has
  an `@[implemented_by]` or `@[extern]` replacement), its hypotheses hold for
  every input the check covers, its conclusion implies the check's assertion,
  it is in a module the build compiles, and `#print axioms` on it lists only
  `propext`, `Classical.choice` and `Quot.sound`. A check that runs the
  program through parsing, IO or a process is not replaced by a theorem about
  a function it calls. A theorem is a check under Rule 4 of the policy: on a
  seeded defect the replaced check fails on, the build fails at that
  theorem's proof. The removal names the theorem and is listed in the Change
  Summary.
- The test driver runs its check groups (the sets of checks it can run
  separately) in parallel, each in a process of its own. Groups share no
  writable resource (a temporary directory, a port, a lock, a state file):
  each gets its own, unique to the group and the invocation (allocated by the
  system, or under a directory that is), so no group's result depends on
  another's order or timing.

## Float checks, arguments and file locks

- State a `Float` bound positively (`unless x <= ceiling` then fail, never
  `if x > ceiling` then fail), as every ordered comparison with NaN is
  false; check `isFinite` on each element before `max`, `min` or a fold over
  them; and compare lengths before `zip`, which drops the longer tail.
- Parse argv into one typed command per mode before any effect, rejecting
  extra, repeated and inapplicable arguments, and a number out of range
  before it is narrowed (`Nat.toUInt32` wraps); `--help` exits before any
  effect.
- Lock a file with lean-posix's `lockFile`, never `IO.FS.Handle.lock` or
  `tryLock`: a handle's lock goes with the handle, which compiled code may
  release right after its last use
  (https://github.com/leanprover/lean4/issues/17029).

## Language and libraries

- Everything is Lean. C only where Lean cannot reach (the binding to a system
  library). No shell, Python or other-language files.
- Before writing C, new machinery or a dependency, check the libraries the
  project already uses, then the owner's other Lean libraries; write no C they
  already cover.

## Generated files

- Put untracked files that the build generates under `.lake/`. A generated
  file is tracked, or lives elsewhere, only when a clean checkout needs it
  before it can be generated, when it is itself a maintained fixture or
  deliverable, or when a tool requires its path; the repository's rules name
  each such exception with its reason and how to regenerate it.

## Warnings

- A warning fails the build (the Lean option `warningAsError`, set in the
  lakefile): fix the code it names, never turn a linter off.

## Imports

- Keep imports narrow: a module imports only what it uses.

## Speed of checks

An agent builds and tests many times in one task, so what one edit costs is
part of the design, from a project's first module.

- No module grows into one that most edits rebuild. Test cases live in
  modules by area, each importing only what it uses; the runner holds only
  `main` and the list. Split a module when an edit of one part of it
  rebuilds the rest and that shows in the build time.
- When waiting for the whole check is a noticeable part of a task's time,
  the project has one command that runs only the check groups an edit can
  change, chosen by imports and by the files a group runs or reads, and
  names the groups it runs and skips. A group it cannot show to be
  unaffected runs, and when it would select none, every group runs. An agent
  uses it while editing.
- The whole check still runs every group, before the commit and at
  integration, starting the longest first.
- A change made for speed drops and weakens no check, and reports the times
  and the number of cases run, before and after, from two runs that passed:
  the same edit or whole run on the same machine, with the build cache in the
  same state, the trees differing only by that change.

## Top-level constants

- An expensive top-level constant with no arguments is a `Thunk`
  (`def x : Thunk T := Thunk.mk fun _ => e`, read with `x.get`), never a plain
  `def x : T := e`: a compiled program computes such a constant at start,
  whatever it then does. `e` stays inside `fun _ =>`: `Thunk.pure e` and a
  constant that reads `x.get` compute at start, and a thunk over another plain
  constant leaves that constant computed at start. Check after a toolchain
  update, as the `lean` skill says.

The `lean` skill says how to check a `Thunk`, how to model recurring shapes (a
restart, several feeding threads, queues, composed machines) and how to audit a
shell against its model.
