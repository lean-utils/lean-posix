lean-posix: let a successor read or set the handed mouse mode without clearing the screen

Question: which interface should give a successor the mouse mode it wants after a hand-over?
Options: an idempotent TermOp that sets the mouse mode, plus a query of the handed one | the setting TermOp only | none, the successor calls reenter

The hand-over carries the mode in wire byte 127 (item 3pbobp), but nothing public
reads it. A successor whose wanted mode differs, or whose predecessor did not say,
can only call `reenter` (clears the screen; stops in the background) or `enter`.
rr2's item eifwyv speaks of sending the mode again when it is unknown. Round
20261128-170609-8add: sol preferred the query and the operation, fable the
operation alone. Both are new public interface.
