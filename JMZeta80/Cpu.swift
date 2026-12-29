//
//  Cpu.swift
//  JMZeta80
//
//  Created by Jose Luis Fernandez-Mayoralas on 2/10/18.
//  Copyright © 2018 Jose Luis Fernandez-Mayoralas. All rights reserved.
//

import Foundation

// id opcode table
let table_NONE = 0
let table_XX = 1
let table_CB = 2
let table_XXCB = 3
let table_ED = 4

enum SwapHL {
    case ix
    case iy
}

public protocol CpuNotifyInternalOperation {
    func tapeLoadStarted()
}

public protocol CentralProcessingUnit {
    var int_req: Bool { get set }
    var nmi_req: Bool { get set }
    
    func org(_ address: UInt16)
    func reset()
    func getFlags() -> UInt8
    func executeNextOpcode()
    func tapeLoaderHook(buffer: [UInt8]?)
    func getInternalRegisters() -> InternalRegisters
}

public struct InternalRegisters {
    public var af: UInt16
    public var bc: UInt16
    public var de: UInt16
    public var hl: UInt16
    public var ix: UInt16
    public var iy: UInt16
    public var pc: UInt16
    public var sp: UInt16
    public var ir: UInt8
    public var i: UInt8
    public var r: UInt8
}

// defines Z80 register structure
struct CpuRegs {
    var main = RegisterBank()
    var alternate = RegisterBank()
    
    var xx: UInt16 = 0
    var ix: UInt16 = 0
    var iy: UInt16 = 0
    var pc: UInt16 = 0
    var sp: UInt16 = 0
    var ir: UInt8 = 0
    
    // Interrupt Vector
    var i: UInt8 = 0xFF
    // Memory refresh
    var r: UInt8 = 0xFF
    
    // 16 bit composite IR register
    var ir_reg: UInt16 {
        get {
            return UInt16(self.i) << 8 + UInt16(self.r)
        }
    }
    
    // undocumented register for flag affection of scf/ccf opcodes
    var q : UInt8 = 0
}

struct InterruptStatus {
    var IFF1: Bool = false
    var IFF2: Bool = false
    var pending_execution: Bool = false
    var int_mode: Int = 0
}

// main cpu class
final public class Cpu: CentralProcessingUnit {
    typealias OpcodeTable = [() -> Void]

    @exclusivity(unchecked) public var operationDelegate: CpuNotifyInternalOperation?
    
    let bus: DataBus
    let clock: SystemClock
    
    @exclusivity(unchecked) var regs = CpuRegs()
    @exclusivity(unchecked) var opcodes: [OpcodeTable]!
    
    @exclusivity(unchecked) var halted = false
    
    @exclusivity(unchecked) var interrupt_status = InterruptStatus()
    @exclusivity(unchecked) public var int_req = false
    @exclusivity(unchecked) public var nmi_req = false
    
    @exclusivity(unchecked) var id_opcode_table = table_NONE
    
    @exclusivity(unchecked) var swap_hl = SwapHL.ix
    
    @exclusivity(unchecked) var xxcb_offset: UInt8 = 0
    
    public init(bus: AccessibleBus, clock: SystemClock) {
        self.bus = DataBus(bus: bus, clock: clock)
        self.clock = clock
        
        opcodes = [OpcodeTable](repeating: OpcodeTable(repeating: {
            // by default, every undocumented and unimplemented opcode will execute NOP
        }, count: 0x100), count: 5)
        
        initOpcodeTable(&opcodes[table_NONE])
        initOpcodeTableCB(&opcodes[table_CB])
        initOpcodeTableED(&opcodes[table_ED])
        initOpcodeTableXX(&opcodes[table_XX])
        initOpcodeTableXXCB(&opcodes[table_XXCB])
        
        reset()
    }
    
    public func reset() {
        regs.pc = 0
        regs.main.bc = 0
        regs.alternate.bc = 0
        regs.main.de = 0
        regs.alternate.de = 0
        regs.main.hl = 0
        regs.alternate.hl = 0
        regs.sp = 0xFFFF
        regs.ix = 0
        regs.iy = 0
        regs.r = 0
        
        regs.main = RegisterBank()
        regs.alternate = RegisterBank()
        
        halted = false
        
        interrupt_status.IFF1 = false
        interrupt_status.IFF2 = false
        interrupt_status.pending_execution = false
        interrupt_status.int_mode = 0
        int_req = false
        nmi_req = false
        
        xxcb_offset = 0
        
        clock.reset()
    }
    
    public func org(_ address: UInt16) {
        regs.pc = address
    }
    
    public func getFlags() -> UInt8 {
        return regs.main.f
    }
    
    public func getInternalRegisters() -> InternalRegisters {
        return InternalRegisters(
            af: regs.main.af,
            bc: regs.main.bc,
            de: regs.main.de,
            hl: regs.main.hl,
            ix: regs.ix,
            iy: regs.iy,
            pc: regs.pc,
            sp: regs.sp,
            ir: regs.ir,
            i: regs.i,
            r: regs.r
        )
    }
    
    // fetch and execute opcode at PC
    public func executeNextOpcode() {
        notifyTapeLoad()
        
        clock.reset()
        
        // check for non maskable interrupt
        guard !ackNmi() else {
            return
        }
        
        // save flags register before execute the opcode
        let fBackup = self.regs.main.f
        
        if !ackInt() {
            interrupt_status.pending_execution = false
            
            repeat {
                fetchAndExec()
            } while id_opcode_table != table_NONE
        }
        
        // test for flags changes and update q register acordingly
        if id_opcode_table != table_NONE || (id_opcode_table == table_NONE && self.regs.ir != 0x37 && self.regs.ir != 0x3F) {
            self.regs.q = fBackup != self.regs.main.f ? 1 : 0
        }
    }
    
    func fetchAndExec() {
        regs.ir = _fetchOpcode()
        opcodes[id_opcode_table][Int(regs.ir)]()
    }
    
    private func _fetchOpcode() -> UInt8 {
        var opcode = bus.read(regs.pc)
        
        if halted {
            opcode = 0x00
        } else {
            regs.pc = regs.pc &+ 1
        }
        
        updateMemoryRefreshRegister(opcode)
        
        clock.add(cycles: 1)
        
        return opcode
    }
    
    func updateMemoryRefreshRegister(_ opcode: Opcode) {
        guard opcode != 0xCB || id_opcode_table == table_NONE else {
            return
        }
        
        // save bit 7 of R to restore after increment
        let bit7 = regs.r & 0x80
        
        // increment only seven bits
        regs.r &= 0x7F
        regs.r = regs.r + 1 <= 0x7F ? regs.r + 1 : 0
        
        // restore bit 7
        regs.r |= bit7
    }
    
    // `address` is the CALL destination loaded into PC. `contentionAddress`, when
    // present, is the address placed on the bus during the internal 1T cycle of
    // CALL (pc+2, the high operand byte, per the WOS breakdown
    // `pc:4,pc+1:3,pc+2:3,[pc+2:1,sp-1:3,sp-2:3]`). It is only used to check
    // memory contention for that cycle, not to read/write memory or jump.
    // RST, NMI and interrupts pass nil because their internal cycle has no
    // separate contention point (RST follows `pc:5`).
    func call(_ address: UInt16, contentionAddress: UInt16? = nil) {
        if let contentionAddress = contentionAddress {
            clock.add(address: contentionAddress, cycles: 1)
        } else {
            clock.add(cycles: 1)
        }
        var sp = regs.sp &- 1
        bus.write(sp, value: regs.pc.high)
        sp = regs.sp &- 2
        bus.write(sp, value: regs.pc.low)
        regs.sp = regs.sp &- 2
        regs.pc = address
    }
    
    func ackNmi() -> Bool {
        guard nmi_req else {
            return false
        }
        
        // Acknowledge an interrupt
        if self.halted {
            self.regs.pc = self.regs.pc &+ 1
            self.halted = false
        }
        
        clock.add(cycles: 4)
        
        self.call(0x0066)
        
        self.interrupt_status.IFF2 = self.interrupt_status.IFF1
        self.interrupt_status.IFF1 = false
        
        self.nmi_req = false
        
        return true
    }
    
    func ackInt() -> Bool {
        guard int_req && interrupt_status.IFF1 && !interrupt_status.pending_execution else {
            return false
        }
        
        // Acknowledge an interrupt
        if halted {
            regs.pc &+= 1
            halted = false
        }
        
        clock.add(cycles: 6)
        
        switch interrupt_status.int_mode {
        case 0:
            // read next instruction from dataBus
            opcodes[id_opcode_table][Int(bus.read())]()
        case 1:
            // do a RST 38
            opcodes[id_opcode_table][0xFF]()
        case 2:
            // During interrupt acknowledge the peripheral drives the low byte of
            // the vector on the data bus. On a 48K Spectrum this is the high
            // impedance value 0xFF (no peripheral drives it), and the Z80 uses
            // all 8 bits without masking bit 0 (e.g. PHM Pegasus places its
            // IM2 vector at 0xFEFF with I=0xFE).
            let vector_address = buildAddress(regs.i, bus.read())
            let routine_address = buildAddress(bus.read(vector_address &+ 1), bus.read(vector_address))
            
            self.call(routine_address)
        default:
            break
        }
        
        interrupt_status.IFF1 = false
        interrupt_status.IFF2 = false
        
        updateMemoryRefreshRegister(0x00)
        
        return true
    }
    
    func buildAddress(_ h: UInt8, _ l: UInt8) -> UInt16 {
        return (UInt16(h) << 8) + UInt16(l)
    }
    
    func addRelative(displacement: UInt8, toAddress address: UInt16) -> UInt16 {
        let abs_displ = displacement.comp2
        return abs_displ < 0 ? address &- UInt16(-abs_displ) : address &+ UInt16(abs_displ)
    }
}

extension Cpu {
    // Tape loader hook hack
    func notifyTapeLoad() {
        guard regs.pc == 0x056B else {
            return
        }

        operationDelegate?.tapeLoadStarted()
    }
    
    public func tapeLoaderHook(buffer: [UInt8]?) {
        if let buf = buffer {
            injectTapeBuffer(buffer: buf)
            
            regs.main.bc = 0xB001
            regs.alternate.af = 0x0145
            regs.main.f.set(bit: FLAG_C)
        } else {
            regs.main.f.reset(bit: FLAG_C)
        }
        
        regs.pc = 0x05E2
    }
    
    private func injectTapeBuffer(buffer: [UInt8]) {
        regs.main.de += 1
        
        for (index, data) in buffer.enumerated() {
            if 0 < index {
                bus.writeNoDelay(regs.ix, value: data)
                regs.ix &+= 1
                regs.main.de -= 1
            }
        }
    }
    

}
