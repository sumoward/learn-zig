# Learning Notes

Work through the [seven Zig lessons](https://github.com/sumoward/learn-zig/blob/master/docs/lessons.md)
with the tests open. Start at [Setup and Build](Setup-and-Build) if you
have not run the fixtures yet.

- **Borrowed versus owned:** a token is a view of input bytes; formatted
  output is an owned allocation. Locate where each stops being usable.
- **Optional versus error:** no battery is a valid snapshot; a malformed
  required metric is not. Compare the two cases with fixture roots.
- **Runtime versus compile time:** the meminfo field names are resolved
  at compile time, but the parser still has to match each runtime line.
  Try misspelling the field name in the table and read the compiler error.
- **Counter semantics:** a first stateful sample or a counter regression
  uses the since-boot average. A repeated sample is 0%. Compare sequential
  stateful runs in a scratch directory with the documented fixture.
- **Atomicity versus coordination:** a rename publishes a complete file;
  it does not serialize independent readers and writers. Stick to one
  monitor instance per state path.

See [AI Lessons Learned](AI-Lessons-Learned) for the concrete failures
that motivated the checks.
