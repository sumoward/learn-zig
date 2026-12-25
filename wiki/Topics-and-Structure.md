# Topics and Structure

| Read | Follow |
| --- | --- |
| [build.zig](https://github.com/sumoward/learn-zig/blob/master/build.zig) | Build, install, run, and test steps |
| [src/main.zig](https://github.com/sumoward/learn-zig/blob/master/src/main.zig) | Options → bounded file reads → snapshot → optional atomic state update → stdout |
| [src/monitor.zig](https://github.com/sumoward/learn-zig/blob/master/src/monitor.zig) | Borrowed byte slices → validated metric values → classification and formatting |
| [tests/cli_smoke.py](https://github.com/sumoward/learn-zig/blob/master/tests/cli_smoke.py) | Human and JSON output, bad arguments, and repeatable CPU state transitions |

Start at `main`, then trace `collect` into `parseCpuTimes` and
`formatWaybar`. Notice which functions do I/O, which only read the
input slice, and which return owned memory. Use [Learning Notes](Learning-Notes)
for exercises that follow the same path.
