<!-- AGENTS.ref.md version: 1.44.0 -->

# Architecture and Maintenance Policy: rules read on demand

Part of the policy in `AGENTS.md`, copied with it and changed only in
agent-kit. These rules bind as the rules there do; `AGENTS.md` names the
action before which each section is read. Rule numbers are `AGENTS.md`'s.

## Writing a decision record

Rule 5 records significant, durable decisions in
`docs/decisions/NNNN-short-title.md`. Create the directory when the first such
decision is needed. Use the next available sequence number and this format:

```md
# Title

## Context
What forces required a decision?

## Decision
What was chosen?

## Alternatives
What materially different options were rejected?

## Consequences
What becomes easier, harder, or constrained?
```

Use the lightest durable location appropriate to the decision:

- a cross-cutting or costly-to-reverse decision belongs in a decision record;
- a module contract belongs in documentation next to that module;
- a non-obvious local reason belongs in a comment next to the affected code;
- a temporary workaround in code we own must state why it exists and the
  condition for its removal; a bug in code we do not own is never worked
  around (Rule 6).

## Writing a queue item

A queue item, a gap's entry included, starts with its title: a short name
of what is wrong or wanted, alone on the item's first line, then an empty
line. The body starts with the
`Question:`/`Options:` pair if the item has an open question; the
statement, evidence and checks go below any such pair, and evidence found
later is added to the body, never to the first line.

An item carries at most one open question; a second question is a second
item. The question is a pair of lines, the first two of the item's body,
right after the empty line under the title.

```
Question: <the question>?
Options: <recommended> | <other> | ...
```

Each is one physical line however long, never hard-wrapped; `Options:` is
directly below `Question:`, and neither appears without the other.
`Options:` has at least two choices separated by ` | `, the recommended
one first. Details of an option go in prose below the pair, never as a
list under `Options:`. An item in "Needs a decision" has such a pair; one
in "Next, in order" has no `Question:` or `Options:` line. When the
question is settled, the pair is replaced, in its place, by one physical
line, likewise never hard-wrapped:

```
Decided by <who> <date> (round <id>): <choice>. Not chosen: <the others>.
```

`<who>` is whoever made the choice; `(round <id>)` names the consult round
that informed it and is left out when there was none. When an item is merged
into another, its evidence and any `Decided` line move to the target; its
open pair does not: it becomes a new item in "Needs a decision" that links
to the target, and the target links to it.

Write "owner decides" in an item only together with the gated element
(Stop and Ask) it names. For any other choice, the item's author holds the
consult round of Stop and Ask before queueing and writes the result into the
item as a `Decided` line; on a split the item is not queued. Verify each
premise and each `Requires` of an item by a command run when the item is
written, and quote the command, its output and the commit it ran against in
the item.

## A ruling while a run holds the repository

Rule 5. A ruling the human makes while a run holds the repository is recorded at once
as an approved item, after the items of earlier rulings not yet started and
ahead of every other item not yet started; a superseded ruling's item not yet
started is closed through the tool with a link to the new one. The item states
the ruling exactly, its scope and what it supersedes; that item's run writes it
to `DECISIONS.md` or a decision record, and until that run is integrated the
item is the ruling's home. If the ruling invalidates the running work, the
session that recorded it stops or redirects the run through the tool and says
so in the item.

## Choosing a design

Rule 6.

Before introducing new code or machinery, choose the first adequate solution
in this order:

1. Check whether the behavior is already provided or the proposed work is
   speculative. Avoid redundant work; do not silently reject an explicit
   requirement as unnecessary. Surface a material mismatch with the goal.
2. Reuse an existing project mechanism that belongs within the same
   architectural boundary.
3. Use the standard library.
4. Use a native platform, language, database, or framework capability.
5. Use an already-adopted dependency within its established architectural role.
6. Compare a minimum direct implementation with a suitable maintained dependency.
   Choose the lower total cognitive, maintenance, and operational cost for the
   required contract. Account for implementation risk, transitive dependencies,
   licensing, updates, and replacement cost. Do not implement complex security
   primitives or protocols merely to avoid adding a dependency.

Dependency types may appear in an integration module whose contract explicitly
depends on that technology. Keep them out of technology-independent domain
contracts when they would leak implementation knowledge or constrain callers.
Do not add pass-through wrappers solely to hide a type name.

Use this order as a decision aid, not a code-golfing rule. Prefer the solution
with the lowest total cognitive and maintenance cost, not necessarily the
fewest lines. Read and trace the affected code before selecting a step.

- Before adding a special case, check whether changing the data representation,
  invariant, or ownership of the behavior can make it part of the normal path.
  Prefer removing exceptional paths over hiding them behind helpers or
  abstractions. Do not force unlike cases together when their contracts,
  failure behavior, or security requirements are materially different.
- Judge complexity by how much knowledge is required to understand and safely
  change the system, not by line counts, function length, file size, class
  count, or similar proxy metrics.
- Every new concept, abstraction, dependency, layer, indirection, execution
  path, and special case must justify its continuing cognitive and maintenance
  cost.
- Distinguish simple from merely easy or familiar. Reject local convenience
  when it entangles otherwise independent state, time, identity, I/O, or
  responsibilities and thereby increases global complexity.
- Prefer a direct implementation when an abstraction does not eliminate more
  complexity than it introduces.
- Prefer changes that reduce the number of concepts, execution paths, and
  places that must change together.
- Keep cohesive code together. Do not split functions, modules, or types merely
  to satisfy style metrics.
- Do not introduce interfaces, factories, wrappers, or layers solely in
  anticipation of hypothetical future requirements.
- Use hard numeric limits only for actual product, platform, or operational
  requirements, such as latency, memory use, bundle size, build time, storage,
  or external API limits.
- When such a limit exists, treat it as a concrete requirement and verify it
  directly. Do not generalize it into arbitrary code-shape rules.

## A consumer of a library

`AGENTS.md`, "Libraries and their consumers", defines candidate, runner and
checks.

- A change is non-breaking for a consumer when its checks pass with that
  consumer's integrated revision as the runner. It is breaking when they need
  an adaptation of the consumer's own code: then the library item and a
  consumer item are queued as a pair naming each other (pairing approves
  nothing: Human Responsibility), and the runner is a committed revision on a
  non-integrated branch that holds the adaptation, named by SHA in the consumer
  item and kept until the pin commit lands; only that runner branch may
  reference an untagged candidate.
- The consumer's adaptation item owns the runner branch. It may make
  provisional commits there that need no full run before them (an exception to
  Rule 9's run before a commit): the run of the checks on the committed runner
  qualifies the runner, and the integration check qualifies the integrated
  commit. The item may end done without integrating the branch; the runner's
  SHA is then named in the item that will integrate it.
- The consumer integrates only after the tag exists, adaptation and pin in one
  commit (each alone would fail its checks: Rule 9). The pin item (the
  adaptation item itself, or the one that integrates after it ended) puts the
  whole adaptation of the verified runner onto main's tip together with the pin
  in that one commit; the runner branch does not move. If main has not moved,
  that commit differs from the runner only in the dependency's source location;
  if it has, no new run on a rebased runner is needed. Either way the full
  checks run on the integration commit (Rule 9's run at integration). Where the
  tool that runs them records their PASS by that commit's tree, they run once
  and the pin commit needs no full run before it; where no tool records that,
  both of Rule 9's runs apply. A failure found after publication is recorded
  durably and blocks adoption until it is diagnosed and a recovery is approved;
  a tag never moves.
- Another consumer the change breaks meets it at its own pin update, as its own
  item; it does not block publication, unless the change needs a coordinated
  cutover, which goes to Stop and Ask. Libraries that consume one another are
  published dependencies first.

## Waits, intervals and race tests

Rule 10's rules for what is built and tested.

- Reproduce intermittent failures with a stress loop, under contention where
  useful. Then wait for an observable event or condition instead of a duration,
  retry an idempotent action until its effect is observed, publish data
  atomically, and report the awaited condition and observed state on timeout.
  Every wait names the positive event or condition it waits for and what
  produces it, never a negative one ("idle for N", "no marker for N"); the
  quiet-command wake below is an exception.
  When a wait awaits an operation's end, its condition is a completion mark
  the producer emits whatever the outcome (or the producer's exit), never the
  expected outcome; judge the outcome after the wait returns.
- Scaling work, iterations, repetitions, or concurrency to make a race
  likely is a delay in disguise: allowed as a labelled diagnostic stress loop,
  never as the regression test for a fix. A regression test for a concurrency
  fix forces the interleaving with synchronization that waits for a positive
  event (a latch, a test hook), shows that the racy path was taken, and is
  recorded failing on the unfixed code and passing with the fix. If a
  candidate test passes on the unfixed code, find the missing trigger or
  assertion; do not enlarge it.
- Periodic catch-up of one's own events is a violation, whatever it is called
  (sweep, safety net, watchdog, catch-up, reconcile loop). A timer-driven
  rescan, resend, or repair of internally produced or lost events is not a fix.
  Instead keep durable state as the source of truth, make progress
  crash-safe before acknowledging (commit each effect and the cursor that
  records it together, or persist a replayable intent before the effect,
  make the effect idempotent and advance the cursor only once the effect is
  confirmed, so that a crash neither skips nor doubles an effect),
  reconcile when producing events, at startup,
  and at handoff, and treat notifications only as wake-ups for consumers.
  Correct the missing producer, consumer, or acknowledgement path. Polling or
  reconciliation of an external system must name that external producer and
  never claim to recover one's own lost events.
- An interval is allowed for a read-only observer only over state produced
  outside its own system that sends no event (a hung OS process, free disk
  space, the wall clock), naming that producer. It never re-checks state its
  own pipeline wrote, read-only or not, and what it finds on the interval
  wakes no agent (save the quiet-command wake below) and repairs nothing. A
  predicate over one's own state that only the interval catches is a
  lost-event bug in its producer, consumer or acknowledgement path.
- A runner may wake the agent that started a command when the command has
  gone quiet: no new output and no exit for an interval the runner declares,
  bounded, with its value and reason stated next to the code. The command is
  an external producer, as a person is; the wake reports the command, how
  long it has been quiet and its last output, and the agent decides. It
  kills, retries and repairs nothing, and it never stands in for an event the
  runner's own system produces. It wakes once per quiet spell: only new
  output or the command's exit ends the wait and lets another start. The
  wake is a report, never a fix: a command that is code of one's own system
  and hangs on its own asynchronous wait remains a bug signal under this
  rule. Ending a hung command is a separate, declared deadline, not this
  wake.
- This rule is about workarounds in code and tooling for one's own
  asynchronous events. Waiting on a person is waiting on an external
  producer: an interval since a question was asked (for example, starting
  another session on independent work once a question has gone unanswered
  for a while) is an external interval, allowed with its value and its
  producer named. It never stands in for a lost internal event and repairs
  nothing.

## Deciding an ungated choice

Before a run stops on an ungated choice, it holds one consult round: it labels
the options (A, B, …) and gives two models of different families (different
developers; versions or sizes of one developer's models are one family) the
same prompt, the item text verbatim and every option, each answering without
the other's answer, with one label and whether any option touches a gated
element. The run checks each claim a vote rests on against the code; a vote
resting on a claim the code contradicts is no vote. When both votes name the
same label, the run decides that option within the item's scope and branch,
commits it as a commit of its own, continues, and records it: a `Decided:`
line in its report (label, both models, commit), and where Rule 5 requires a
decision record, one that gives each model's vote and the commit whose revert
undoes the decision. Different labels, a conditional vote or a vote for an
unlisted option is a split. A split, a round with no answer and a denied
consult stop the run, which names which one. A split is never broken by a
third model or a second round.

A model fails when its consult call returns no answer (a usage limit, an
error); a refusal or a "gated" answer is an answer. A failed model sits out the
round: with one answer the run decides the same way and records a
`SINGLE-MODEL` verdict in its report and the item (the answering model, the
other's failure, the prompt verbatim, the commit it judged against, `re-ask
pending`). The coordinator re-asks the missing model with the identical
prompt, at its start and at each item handoff, for every record marked
`re-ask pending`. An agreeing answer completes the record; a disagreeing one
reopens the decision as a new item citing both answers and the decision's
commit, and the decision stands until that item changes it. With no answer
the run ends BLOCKED, naming who can restore the consult.
