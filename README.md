# JMZeta80

JMZeta80 is a Z80 CPU emulation framework written in Swift. It is the CPU core
used by [Sems](https://github.com/jmayoralas/Sems), a ZX Spectrum 48K emulator
for macOS, but the library is independent of any specific machine: the caller
provides the memory/IO bus and the clock, and JMZeta80 executes Z80
instructions on top of them.

## Features

- Z80 instruction set, including undocumented opcodes, across the main, `CB`,
  `ED`, `DD`/`FD` and `DDCB`/`FDCB` tables.
- Interrupt modes 0, 1 and 2, plus non-maskable interrupts (NMI).
- Memory contention support through the `SystemClock` protocol: the CPU calls
  `add(address:cycles:)` at contention points, and the clock implementation
  decides how many T-states those accesses actually take.
- Access to the internal register set (`getInternalRegisters()`) for debuggers
  and tests.
- Tape loader hook for the ZX Spectrum 48K ROM loader (`operationDelegate` and
  `tapeLoaderHook(buffer:)`).
- No third-party dependencies.

## Requirements

- macOS 13.0 or later.
- Swift 5 language mode (the package manifest uses `swift-tools-version: 5.9`).
- Xcode to run the test suite: the command line tools alone do not include
  XCTest.

## Repository layout

- `JMZeta80/` — CPU sources: core, ALU, registers, bus/clock protocols and the
  opcode tables.
- `JMZeta80Tests/` — XCTest suite and a minimal `TestBus`/`Clock` implementation.
- `Package.swift` — SwiftPM manifest exposing the `JMZeta80` library.
- `JMZeta80.xcodeproj` — Xcode project with the framework and test targets.

## Building and testing

With SwiftPM:

```bash
swift build
swift test
```

The test suite currently contains 124 tests covering registers, ALU
operations, opcode decoding, documented and undocumented opcodes, interrupt
behaviour, timing and bus interaction.

With Xcode, open `JMZeta80.xcodeproj` and run the `JMZeta80` scheme tests.

## Adding to a project

In an Xcode project, add the `JMZeta80` directory as a local Swift package. In
another SwiftPM package:

```swift
dependencies: [
    .package(path: "../JMZeta80")
]
```

and add `JMZeta80` as a target dependency.

## Integration

JMZeta80 needs two caller-provided pieces:

- An `AccessibleBus` implementation for memory and I/O reads and writes.
- A `SystemClock` implementation that accumulates T-states and applies memory
  contention where needed.

```swift
import JMZeta80

final class MemoryBus: AccessibleBus {
    var memory = [UInt8](repeating: 0, count: 0x10000)

    func read(_ address: UInt16) -> UInt8 {
        return memory[Int(address)]
    }

    func write(_ address: UInt16, value: UInt8) {
        memory[Int(address)] = value
    }

    func ioRead(_ address: UInt16) -> UInt8 {
        return 0xFF
    }

    func ioWrite(_ address: UInt16, value: UInt8) {
        // Handle port writes here.
    }
}

final class SimpleClock: SystemClock {
    private var cycles = 0

    func add(cycles: Int) {
        self.cycles += cycles
    }

    func add(address: UInt16, cycles: Int) {
        self.cycles += cycles // Apply contention delays here if needed.
    }

    func getCycles() -> Int {
        return cycles
    }

    func reset() {
        cycles = 0
    }
}

let clock = SimpleClock()
let bus = MemoryBus()
let cpu = Cpu(bus: bus, clock: clock)

bus.memory[0x0000] = 0x00 // NOP
cpu.org(0x0000)
cpu.executeNextOpcode()
```

### CPU API

- `Cpu(bus:clock:)` — creates the CPU.
- `org(_:)` — sets `PC`.
- `reset()` — resets registers and state.
- `executeNextOpcode()` — fetches and executes one instruction, handling
  pending `int_req`/`nmi_req` first. The clock is reset at the start of each
  call, so `getCycles()` reflects the T-states used by that instruction.
- `getInternalRegisters()` — returns a snapshot of the Z80 registers.
- `getFlags()` — returns the main flags register.
- `int_req` / `nmi_req` — maskable and non-maskable interrupt requests.
- `operationDelegate` and `tapeLoaderHook(buffer:)` — optional hooks used by
  the ZX Spectrum 48K ROM tape loader path.

## Notes and limitations

- JMZeta80 emulates the CPU only: memory, ULA, screen and tape hardware belong
  to the integrating emulator.
- Base instruction T-states are modelled by the CPU; contention penalties are
  entirely the responsibility of the `SystemClock` implementation.
- The tape loader hook targets the ZX Spectrum 48K ROM loader addresses
  (`0x056B` and `0x05E2`) and is not a generic cassette interface.
