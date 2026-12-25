//
//  Dalvik.swift
//  Yomu
//
//  Instruction decoding for the Dalvik bytecode an extension is compiled to:
//  how wide every opcode is, what it is called, and which ones the runtime's
//  interpreter knows how to execute.
//

import Foundation

enum Dalvik {
    struct Instruction {
        let index: Int
        let opcode: UInt16
        let name: String
        let width: Int
    }

    /// Width in 16-bit code units, from the instruction formats in the Dalvik spec.
    static func width(of opcode: UInt16) -> Int {
        switch opcode {
        // Formats with one unit
        case 0x00, 0x01, 0x04, 0x07, 0x0A...0x0E, 0x0F...0x12,
             0x1D, 0x1E, 0x21, 0x27, 0x28,
             0x7B...0x8F,
             0xB0...0xCF:
            return 1

        // 22x / 32x / 21s / 21h / 21c / 22c / 23x / 22t / 21t / 22s / 22b / 20t
        case 0x02, 0x05, 0x08, 0x13, 0x15, 0x16, 0x19, 0x1A, 0x1C,
             0x1F, 0x20, 0x22, 0x23,
             0x29,
             0x2D...0x31, 0x32...0x3D,
             0x44...0x6D,
             0x90...0xAF,
             0xD0...0xD7, 0xD8...0xE2,
             0xFE, 0xFF:
            return 2

        // 32x / 31i / 31c / 35c / 3rc / 31t
        case 0x03, 0x06, 0x09,
             0x14, 0x17,
             0x1B,
             0x24, 0x25, 0x26,
             0x2A, 0x2B, 0x2C,
             0x6E...0x72, 0x74...0x78,
             0xFC, 0xFD:
            return 3

        // 51l and the polymorphic invokes
        case 0x18, 0xFA, 0xFB:
            return opcode == 0x18 ? 5 : 4

        default:
            return 1
        }
    }

    static func name(of opcode: UInt16) -> String {
        switch opcode {
        case 0x00: return "nop"
        case 0x01: return "move"
        case 0x02: return "move/from16"
        case 0x03: return "move/16"
        case 0x04: return "move-wide"
        case 0x05: return "move-wide/from16"
        case 0x06: return "move-wide/16"
        case 0x07: return "move-object"
        case 0x08: return "move-object/from16"
        case 0x09: return "move-object/16"
        case 0x0A: return "move-result"
        case 0x0B: return "move-result-wide"
        case 0x0C: return "move-result-object"
        case 0x0D: return "move-exception"
        case 0x0E: return "return-void"
        case 0x0F: return "return"
        case 0x10: return "return-wide"
        case 0x11: return "return-object"
        case 0x12: return "const/4"
        case 0x13: return "const/16"
        case 0x14: return "const"
        case 0x15: return "const/high16"
        case 0x16: return "const-wide/16"
        case 0x17: return "const-wide/32"
        case 0x18: return "const-wide"
        case 0x19: return "const-wide/high16"
        case 0x1A: return "const-string"
        case 0x1B: return "const-string/jumbo"
        case 0x1C: return "const-class"
        case 0x1D: return "monitor-enter"
        case 0x1E: return "monitor-exit"
        case 0x1F: return "check-cast"
        case 0x20: return "instance-of"
        case 0x21: return "array-length"
        case 0x22: return "new-instance"
        case 0x23: return "new-array"
        case 0x24: return "filled-new-array"
        case 0x25: return "filled-new-array/range"
        case 0x26: return "fill-array-data"
        case 0x27: return "throw"
        case 0x28: return "goto"
        case 0x29: return "goto/16"
        case 0x2A: return "goto/32"
        case 0x2B: return "packed-switch"
        case 0x2C: return "sparse-switch"
        case 0x2D: return "cmpl-float"
        case 0x2E: return "cmpg-float"
        case 0x2F: return "cmpl-double"
        case 0x30: return "cmpg-double"
        case 0x31: return "cmp-long"
        case 0x32: return "if-eq"
        case 0x33: return "if-ne"
        case 0x34: return "if-lt"
        case 0x35: return "if-ge"
        case 0x36: return "if-gt"
        case 0x37: return "if-le"
        case 0x38: return "if-eqz"
        case 0x39: return "if-nez"
        case 0x3A: return "if-ltz"
        case 0x3B: return "if-gez"
        case 0x3C: return "if-gtz"
        case 0x3D: return "if-lez"
        case 0x44: return "aget"
        case 0x45: return "aget-wide"
        case 0x46: return "aget-object"
        case 0x47: return "aget-boolean"
        case 0x48: return "aget-byte"
        case 0x49: return "aget-char"
        case 0x4A: return "aget-short"
        case 0x4B: return "aput"
        case 0x4C: return "aput-wide"
        case 0x4D: return "aput-object"
        case 0x4E: return "aput-boolean"
        case 0x4F: return "aput-byte"
        case 0x50: return "aput-char"
        case 0x51: return "aput-short"
        case 0x52: return "iget"
        case 0x53: return "iget-wide"
        case 0x54: return "iget-object"
        case 0x55: return "iget-boolean"
        case 0x56: return "iget-byte"
        case 0x57: return "iget-char"
        case 0x58: return "iget-short"
        case 0x59: return "iput"
        case 0x5A: return "iput-wide"
        case 0x5B: return "iput-object"
        case 0x5C: return "iput-boolean"
        case 0x5D: return "iput-byte"
        case 0x5E: return "iput-char"
        case 0x5F: return "iput-short"
        case 0x60: return "sget"
        case 0x61: return "sget-wide"
        case 0x62: return "sget-object"
        case 0x63: return "sget-boolean"
        case 0x64: return "sget-byte"
        case 0x65: return "sget-char"
        case 0x66: return "sget-short"
        case 0x67: return "sput"
        case 0x68: return "sput-wide"
        case 0x69: return "sput-object"
        case 0x6A: return "sput-boolean"
        case 0x6B: return "sput-byte"
        case 0x6C: return "sput-char"
        case 0x6D: return "sput-short"
        case 0x6E: return "invoke-virtual"
        case 0x6F: return "invoke-super"
        case 0x70: return "invoke-direct"
        case 0x71: return "invoke-static"
        case 0x72: return "invoke-interface"
        case 0x74: return "invoke-virtual/range"
        case 0x75: return "invoke-super/range"
        case 0x76: return "invoke-direct/range"
        case 0x77: return "invoke-static/range"
        case 0x78: return "invoke-interface/range"
        // Unary and binary operations share their formats.
        case 0x7B: return "neg-int"
        case 0x7C: return "not-int"
        case 0x7D: return "neg-long"
        case 0x7E: return "not-long"
        case 0x7F: return "neg-float"
        case 0x80: return "neg-double"
        case 0x81: return "int-to-long"
        case 0x82: return "int-to-float"
        case 0x83: return "int-to-double"
        case 0x84: return "long-to-int"
        case 0x85: return "long-to-float"
        case 0x86: return "long-to-double"
        case 0x87: return "float-to-int"
        case 0x88: return "float-to-long"
        case 0x89: return "float-to-double"
        case 0x8A: return "double-to-int"
        case 0x8B: return "double-to-long"
        case 0x8C: return "double-to-float"
        case 0x8D: return "int-to-byte"
        case 0x8E: return "int-to-char"
        case 0x8F: return "int-to-short"
        case 0x90: return "add-int"
        case 0x91: return "sub-int"
        case 0x92: return "mul-int"
        case 0x93: return "div-int"
        case 0x94: return "rem-int"
        case 0x95: return "and-int"
        case 0x96: return "or-int"
        case 0x97: return "xor-int"
        case 0x98: return "shl-int"
        case 0x99: return "shr-int"
        case 0x9A: return "ushr-int"
        case 0x9B: return "add-long"
        case 0x9C: return "sub-long"
        case 0x9D: return "mul-long"
        case 0x9E: return "div-long"
        case 0x9F: return "rem-long"
        case 0xA0: return "and-long"
        case 0xA1: return "or-long"
        case 0xA2: return "xor-long"
        case 0xA3: return "shl-long"
        case 0xA4: return "shr-long"
        case 0xA5: return "ushr-long"
        case 0xA6: return "add-float"
        case 0xA7: return "sub-float"
        case 0xA8: return "mul-float"
        case 0xA9: return "div-float"
        case 0xAA: return "rem-float"
        case 0xAB: return "add-double"
        case 0xAC: return "sub-double"
        case 0xAD: return "mul-double"
        case 0xAE: return "div-double"
        case 0xAF: return "rem-double"
        case 0xD0: return "add-int/lit16"
        case 0xD1: return "rsub-int"
        case 0xD2: return "mul-int/lit16"
        case 0xD3: return "div-int/lit16"
        case 0xD4: return "rem-int/lit16"
        case 0xD5: return "and-int/lit16"
        case 0xD6: return "or-int/lit16"
        case 0xD7: return "xor-int/lit16"
        case 0xD8: return "add-int/lit8"
        case 0xD9: return "rsub-int/lit8"
        case 0xDA: return "mul-int/lit8"
        case 0xDB: return "div-int/lit8"
        case 0xDC: return "rem-int/lit8"
        case 0xDD: return "and-int/lit8"
        case 0xDE: return "or-int/lit8"
        case 0xDF: return "xor-int/lit8"
        case 0xE0: return "shl-int/lit8"
        case 0xE1: return "shr-int/lit8"
        case 0xE2: return "ushr-int/lit8"
        case 0xFA: return "invoke-polymorphic"
        case 0xFB: return "invoke-polymorphic/range"
        case 0xFC: return "invoke-custom"
        case 0xFD: return "invoke-custom/range"
        case 0xFE: return "const-method-handle"
        case 0xFF: return "const-method-type"
        default:
            return String(format: "unused_0x%02X", opcode)
        }
    }

    /// Walking a method can meet a switch or array payload embedded in its code.
    /// Those words are data, not instructions, so decoding stops there and says so.
    struct DecodeResult {
        let instructions: [Instruction]
        let stoppedAtPayload: Bool
        var decodedUnits: Int { instructions.reduce(0) { $0 + $1.width } }
    }

    /// Payload markers that appear in a code item's word stream.
    static func isPayloadMarker(_ word: UInt16) -> Bool {
        word == 0x0100 || word == 0x0200 || word == 0x0300
    }

    /// Walks a method's code, one instruction at a time.
    static func decode(units: [UInt16]) -> DecodeResult {
        var instructions: [Instruction] = []
        var index = 0
        var stopped = false

        while index < units.count {
            if isPayloadMarker(units[index]) {
                stopped = true
                break
            }

            let opcode = units[index] & 0xFF
            let width = width(of: opcode)

            // A payload can start inside what looks like an instruction: only a
            // complete instruction that fits is accepted.
            guard index + width <= units.count else {
                stopped = true
                break
            }

            instructions.append(
                Instruction(
                    index: index,
                    opcode: opcode,
                    name: name(of: opcode),
                    width: width
                )
            )
            index += max(width, 1)
        }

        return DecodeResult(instructions: instructions, stoppedAtPayload: stopped)
    }

    /// One instruction with the operands the interpreter needs, decoded from its
    /// format (see the instruction formats document). The type holds no reference
    /// values, so fetching a decoded instruction while the interpreter runs copies
    /// plain integers and never touches a retain count.
    struct Operation {
        let opcode: UInt16
        let width: Int
        var a: Int = 0
        var b: Int = 0
        var c: Int = 0
        var literal: Int64 = 0
        /// Index into the string, type, field or method pool.
        var reference: Int = 0
        /// Absolute branch target, in code units.
        var target: Int = 0
        /// How many argument registers an invoke or filled-new-array passes.
        var argumentCount: Int = 0
        /// The argument registers: for the 35c form the five 4-bit registers packed
        /// low to high, and for the 3rc form the first register of the run.
        var argumentRegisters: Int = 0

        /// The instruction's name, built only when something asks (trace and errors).
        var name: String { Dalvik.name(of: opcode) }

        /// Whether the arguments are a run from `argumentRegisters` (3rc) rather
        /// than registers packed into nibbles (35c).
        @inline(__always)
        var hasRangeArguments: Bool {
            switch opcode {
            case 0x25, 0x74...0x78, 0xFB, 0xFD: return true
            default: return false
            }
        }
    }

    static func operation(units: [UInt16], at index: Int) -> Operation? {
        guard index >= 0, index < units.count else { return nil }

        let word0 = units[index]
        let opcode = word0 & 0xFF
        let width = width(of: opcode)
        guard index + width <= units.count else { return nil }

        var op = Operation(opcode: opcode, width: width)

        func word(_ offset: Int) -> UInt16 {
            units[index + offset]
        }

        switch opcode {
        // 10x: no operands
        case 0x00, 0x0E:
            break

        // 12x: vA, vB
        case 0x01, 0x04, 0x07, 0x21, 0x7B...0x8F, 0xB0...0xCF:
            op.a = Int((word0 >> 8) & 0xF)
            op.b = Int((word0 >> 12) & 0xF)

        // 22x: vAA, vBBBB
        case 0x02, 0x05, 0x08:
            op.a = Int(word0 >> 8)
            op.b = Int(word(1))

        // 32x: vAAAA, vBBBB
        case 0x03, 0x06, 0x09:
            op.a = Int(word(1))
            op.b = Int(word(2))

        // 11x: vAA
        case 0x0A...0x0D, 0x0F...0x11, 0x1D, 0x1E, 0x27:
            op.a = Int(word0 >> 8)

        // 11n: vA, #+B (4-bit signed literal)
        case 0x12:
            op.a = Int((word0 >> 8) & 0xF)
            let nibble = Int8(bitPattern: UInt8(((word0 >> 12) & 0xF) << 4)) >> 4
            op.literal = Int64(nibble)

        // 10t: +AA
        case 0x28:
            op.literal = Int64(Int8(bitPattern: UInt8(word0 >> 8)))
            op.target = index + Int(op.literal)

        // 20t: +AAAA
        case 0x29:
            op.literal = Int64(Int16(bitPattern: word(1)))
            op.target = index + Int(op.literal)

        // 30t: +AAAAAAAA
        case 0x2A:
            op.literal = Int64(Int32(bitPattern: UInt32(word(1)) | UInt32(word(2)) << 16))
            op.target = index + Int(op.literal)

        // 21s: vAA, #+BBBB
        case 0x13, 0x16:
            op.a = Int(word0 >> 8)
            op.literal = Int64(Int16(bitPattern: word(1)))

        // 21h: vAA, #+BBBB0000
        case 0x15:
            op.a = Int(word0 >> 8)
            op.literal = Int64(Int32(Int16(bitPattern: word(1))) << 16)

        // 21h: vAA, #+BBBB000000000000
        case 0x19:
            op.a = Int(word0 >> 8)
            op.literal = Int64(Int16(bitPattern: word(1))) << 48

        // 31i: vAA, #+BBBBBBBB
        case 0x14, 0x17:
            op.a = Int(word0 >> 8)
            op.literal = Int64(Int32(bitPattern: UInt32(word(1)) | UInt32(word(2)) << 16))

        // 51l: vAA, #+BBBBBBBBBBBBBBBB
        case 0x18:
            op.a = Int(word0 >> 8)
            op.literal = Int64(
                bitPattern: UInt64(word(1))
                    | UInt64(word(2)) << 16
                    | UInt64(word(3)) << 32
                    | UInt64(word(4)) << 48
            )

        // 21c: vAA, kind@BBBB
        case 0x1A, 0x1C, 0x1F, 0x22, 0x60...0x6D:
            op.a = Int(word0 >> 8)
            op.reference = Int(word(1))

        // 31c: vAA, string@BBBBBBBB
        case 0x1B:
            op.a = Int(word0 >> 8)
            op.reference = Int(word(1)) | Int(word(2)) << 16

        // 22c: vA, vB, kind@CCCC
        case 0x20, 0x23, 0x52...0x5F:
            op.a = Int((word0 >> 8) & 0xF)
            op.b = Int((word0 >> 12) & 0xF)
            op.reference = Int(word(1))

        // 23x: vAA, vBB, vCC
        case 0x2D...0x31, 0x44...0x51, 0x90...0xAF:
            op.a = Int(word0 >> 8)
            op.b = Int(word(1) & 0xFF)
            op.c = Int(word(1) >> 8)

        // 22t: vA, vB, +CCCC
        case 0x32...0x37:
            op.a = Int((word0 >> 8) & 0xF)
            op.b = Int((word0 >> 12) & 0xF)
            op.literal = Int64(Int16(bitPattern: word(1)))
            op.target = index + Int(op.literal)

        // 21t: vAA, +BBBB
        case 0x38...0x3D:
            op.a = Int(word0 >> 8)
            op.literal = Int64(Int16(bitPattern: word(1)))
            op.target = index + Int(op.literal)

        // 22s: vA, vB, #+CCCC
        case 0xD0...0xD7:
            op.a = Int((word0 >> 8) & 0xF)
            op.b = Int((word0 >> 12) & 0xF)
            op.literal = Int64(Int16(bitPattern: word(1)))

        // 22b: vAA, vBB, #+CC
        case 0xD8...0xE2:
            op.a = Int(word0 >> 8)
            op.b = Int(word(1) & 0xFF)
            op.literal = Int64(Int8(bitPattern: UInt8(word(1) >> 8)))

        // 35c: {vC, vD, vE, vF, vG}, kind@BBBB
        case 0x24, 0x6E...0x72, 0xFA, 0xFC:
            let count = Int((word0 >> 12) & 0xF)
            let g = Int((word0 >> 8) & 0xF)
            let last = word(2)
            op.reference = Int(word(1))
            op.argumentCount = min(count, 5)
            op.argumentRegisters = Int(last) | (g << 16)

        // 3rc: {vCCCC .. vNNNN}, kind@BBBB
        case 0x25, 0x74...0x78, 0xFB, 0xFD:
            let count = Int(word0 >> 8)
            let first = Int(word(2))
            op.reference = Int(word(1))
            op.argumentCount = count
            op.argumentRegisters = first

        // 31t: vAA, +BBBBBBBB
        case 0x26, 0x2B, 0x2C:
            op.a = Int(word0 >> 8)
            op.literal = Int64(Int32(bitPattern: UInt32(word(1)) | UInt32(word(2)) << 16))
            op.target = index + Int(op.literal)

        default:
            break
        }

        return op
    }

    /// Opcodes the interpreter can execute today. Everything else decodes and
    /// reports itself as unsupported instead of guessing.
    static func isImplemented(_ opcode: UInt16) -> Bool {
        switch opcode {
        case 0x00...0x6D,
             0x6E...0x8F,
             0x90...0xE2:
            return true
        default:
            return false
        }
    }
}
