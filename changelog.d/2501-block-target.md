### Fixed (sequencer)

- **A Deep Sky Object block shows and edits its target** (#2501): select the block to give its target a name and coordinates; the slews and centering steps in it say that they go there, and a step can have its own coordinates instead. A block without a target used to send the mount to RA 0h Dec 0°; now the step fails, names the block, and the plan goes on. Center After Drift and a re-center before guiding starts again keep the mount where the last step sent it, also when that step has its own coordinates.
