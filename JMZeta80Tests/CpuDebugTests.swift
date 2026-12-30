//
//  CpuDebugTests.swift
//  JMZeta80Tests
//
//  Tests for the debug state API (CpuDebugState, getDebugState,
//  setDebugState). Debugger phase 0.
//

import XCTest
@testable import JMZeta80

class CpuDebugTests: XCTestCase {
    let clock = Clock()
    var bus: TestBus!
    
    var cpu: Cpu!
    
    override func setUp() {
        bus = TestBus(clock: clock)
        cpu = Cpu(bus: bus, clock: clock)
    }

    override func tearDown() {
    }

    // MARK: Debug state tests
    
    func test_debug_state_after_reset() {
        cpu.reset()
        
        let state = cpu.getDebugState()
        
        // register banks keep the RegisterBank default values after reset
        XCTAssertEqual(state.af, 0xFFFF)
        XCTAssertEqual(state.afAlt, 0xFFFF)
        XCTAssertEqual(state.bc, 0xFFFF)
        XCTAssertEqual(state.bcAlt, 0xFFFF)
        XCTAssertEqual(state.de, 0xFFFF)
        XCTAssertEqual(state.deAlt, 0xFFFF)
        XCTAssertEqual(state.hl, 0xFFFF)
        XCTAssertEqual(state.hlAlt, 0xFFFF)
        
        XCTAssertEqual(state.ix, 0)
        XCTAssertEqual(state.iy, 0)
        XCTAssertEqual(state.pc, 0)
        XCTAssertEqual(state.sp, 0xFFFF)
        
        // reset() does not touch I; it keeps its power-on value
        XCTAssertEqual(state.i, 0xFF)
        XCTAssertEqual(state.r, 0)
        
        XCTAssertFalse(state.iff1)
        XCTAssertFalse(state.iff2)
        XCTAssertEqual(state.interruptMode, 0)
        XCTAssertFalse(state.halted)
        XCTAssertFalse(state.pendingExecution)
    }
    
    func test_debug_state_ex_af_af_and_exx() {
        cpu.reset()
        
        // ex af,af'
        bus.write(0x0000, data: [0x08])
        cpu.regs.main.af = 0xAABB
        cpu.regs.alternate.af = 0xBBCC
        cpu.executeNextOpcode()
        
        var state = cpu.getDebugState()
        XCTAssertEqual(state.af, 0xBBCC)
        XCTAssertEqual(state.afAlt, 0xAABB)
        
        // exx
        bus.write(0x0001, data: [0xD9])
        cpu.regs.main.bc = 0x1111
        cpu.regs.main.de = 0x2222
        cpu.regs.main.hl = 0x3333
        cpu.regs.alternate.bc = 0x4444
        cpu.regs.alternate.de = 0x5555
        cpu.regs.alternate.hl = 0x6666
        cpu.executeNextOpcode()
        
        state = cpu.getDebugState()
        XCTAssertEqual(state.bc, 0x4444)
        XCTAssertEqual(state.de, 0x5555)
        XCTAssertEqual(state.hl, 0x6666)
        XCTAssertEqual(state.bcAlt, 0x1111)
        XCTAssertEqual(state.deAlt, 0x2222)
        XCTAssertEqual(state.hlAlt, 0x3333)
    }
    
    func test_debug_state_ix_iy_i_r_sp() {
        cpu.reset()
        
        // ld ix,0x1234
        bus.write(0x0000, data: [0xDD, 0x21, 0x34, 0x12])
        cpu.executeNextOpcode()
        
        // ld iy,0x5678
        bus.write(0x0004, data: [0xFD, 0x21, 0x78, 0x56])
        cpu.executeNextOpcode()
        
        var state = cpu.getDebugState()
        XCTAssertEqual(state.ix, 0x1234)
        XCTAssertEqual(state.iy, 0x5678)
        
        // ld i,a / ld r,a
        cpu.regs.main.a = 0xAB
        bus.write(0x0008, data: [0xED, 0x47])
        cpu.executeNextOpcode()
        bus.write(0x000A, data: [0xED, 0x4F])
        cpu.executeNextOpcode()
        
        state = cpu.getDebugState()
        XCTAssertEqual(state.i, 0xAB)
        XCTAssertEqual(state.r, 0xAB)
        
        // ld sp,hl
        cpu.regs.main.hl = 0x8000
        bus.write(0x000C, data: [0xF9])
        cpu.executeNextOpcode()
        
        state = cpu.getDebugState()
        XCTAssertEqual(state.sp, 0x8000)
    }
    
    func test_debug_state_interrupts() {
        cpu.reset()
        
        // ei sets both flip-flops and marks a pending execution
        bus.write(0x0000, data: [0xFB])
        cpu.executeNextOpcode()
        
        var state = cpu.getDebugState()
        XCTAssertTrue(state.iff1)
        XCTAssertTrue(state.iff2)
        XCTAssertTrue(state.pendingExecution)
        
        // di clears both flip-flops (pending execution is cleared at the
        // start of the next opcode execution)
        bus.write(0x0001, data: [0xF3])
        cpu.executeNextOpcode()
        
        state = cpu.getDebugState()
        XCTAssertFalse(state.iff1)
        XCTAssertFalse(state.iff2)
        XCTAssertFalse(state.pendingExecution)
        
        // im 2 / im 0 / im 1
        bus.write(0x0002, data: [0xED, 0x5E])
        cpu.executeNextOpcode()
        XCTAssertEqual(cpu.getDebugState().interruptMode, 2)
        
        bus.write(0x0004, data: [0xED, 0x46])
        cpu.executeNextOpcode()
        XCTAssertEqual(cpu.getDebugState().interruptMode, 0)
        
        bus.write(0x0006, data: [0xED, 0x56])
        cpu.executeNextOpcode()
        XCTAssertEqual(cpu.getDebugState().interruptMode, 1)
        
        // halt
        bus.write(0x0008, data: [0x76])
        cpu.executeNextOpcode()
        XCTAssertTrue(cpu.getDebugState().halted)
    }
    
    func test_set_debug_state_round_trip() {
        cpu.reset()
        
        var state = cpu.getDebugState()
        state.af = 0x1234
        state.bc = 0x9ABC
        state.de = 0x1111
        state.hl = 0x3333
        state.afAlt = 0x5678
        state.bcAlt = 0xDEAD
        state.deAlt = 0x2222
        state.hlAlt = 0x4444
        state.ix = 0x5555
        state.iy = 0x6666
        state.pc = 0x7000
        state.sp = 0x8000
        state.i = 0xC0
        state.r = 0x07
        state.iff1 = true
        state.iff2 = false
        state.interruptMode = 2
        state.halted = false
        state.pendingExecution = true
        
        // q is an internal flag; setDebugState must reset it to 0
        cpu.regs.q = 1
        // external interrupt inputs must not be touched by setDebugState
        cpu.int_req = true
        cpu.nmi_req = true
        
        cpu.setDebugState(state)
        
        XCTAssertEqual(cpu.getDebugState(), state)
        XCTAssertEqual(cpu.regs.q, 0)
        XCTAssertTrue(cpu.int_req)
        XCTAssertTrue(cpu.nmi_req)
    }
    
    func test_set_debug_state_then_execute() {
        cpu.reset()
        
        var state = cpu.getDebugState()
        state.hl = 0x1234
        state.pc = 0x4000
        state.sp = 0xFFFE
        cpu.setDebugState(state)
        
        // ld bc,0x1234 ; jp (hl)
        bus.write(0x4000, data: [0x01, 0x34, 0x12, 0xE9])
        
        // execution starts at the PC restored by setDebugState and uses
        // the restored registers
        cpu.executeNextOpcode()
        
        var newState = cpu.getDebugState()
        XCTAssertEqual(newState.bc, 0x1234)
        XCTAssertEqual(newState.pc, 0x4003)
        
        cpu.executeNextOpcode()
        
        newState = cpu.getDebugState()
        XCTAssertEqual(newState.pc, 0x1234)
    }
    
    func test_set_debug_state_halted() {
        cpu.reset()
        
        var state = cpu.getDebugState()
        state.pc = 0x4000
        state.halted = true
        cpu.setDebugState(state)
        
        // while halted, the fetched opcode is replaced by a NOP and the
        // PC does not advance (jp 0x4000 must not be executed)
        bus.write(0x4000, data: [0xC3, 0x00, 0x40])
        cpu.executeNextOpcode()
        
        let newState = cpu.getDebugState()
        XCTAssertTrue(newState.halted)
        XCTAssertEqual(newState.pc, 0x4000)
    }
}