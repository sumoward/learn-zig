# Setup and Build

Use Linux for live `/proc` and `/sys` metrics. Download
[Zig 0.14.1](https://ziglang.org/download/#release-0.14.1) for your Linux
architecture, extract it, and add the directory containing `zig` to
`PATH`. From the root of a clone:

```sh
zig version  # 0.14.1
zig build -Doptimize=ReleaseSafe
zig build test --summary all
./zig-out/bin/omarchy-sysmon --proc-root examples/proc --sys-root examples/sys --sample-ms 0
python3 tests/cli_smoke.py
```

The fixture run works without Waybar or laptop hardware. Expect 16.5%
CPU, 50.0% memory used, and 87% battery. For live metrics omit the fixture
flags. For installation and a complete Waybar configuration, see the
[README](https://github.com/sumoward/learn-zig/blob/master/README.md#waybar).
Continue with [Topics and Structure](Topics-and-Structure).
