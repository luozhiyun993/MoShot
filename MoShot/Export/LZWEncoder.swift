import Foundation

/// GIF-flavoured LZW: variable-width codes up to 12 bits, packed LSB-first into
/// sub-blocks of at most 255 bytes.
struct LZWEncoder {
    private static let tableSize = 8192
    private static let maxCodes = 4096

    private var keys = [Int32](repeating: -1, count: LZWEncoder.tableSize)
    private var values = [UInt16](repeating: 0, count: LZWEncoder.tableSize)

    /// Appends the image data for `input` (palette indices) to `out`: the minimum code size,
    /// the data sub-blocks and the block terminator.
    mutating func encode(_ input: UnsafeBufferPointer<UInt8>, minCodeSize: Int, into out: inout [UInt8]) {
        out.append(UInt8(minCodeSize))

        let clearCode = 1 << minCodeSize
        let endCode = clearCode + 1
        var nextCode = endCode + 1
        var codeSize = minCodeSize + 1

        var bitBuffer: UInt32 = 0
        var bitCount = 0
        var blockStart = out.count
        var blockLength = 0
        out.append(0)

        func emit(_ code: Int) {
            bitBuffer |= UInt32(code) << UInt32(bitCount)
            bitCount += codeSize
            while bitCount >= 8 {
                out.append(UInt8(bitBuffer & 0xFF))
                bitBuffer >>= 8
                bitCount -= 8
                blockLength += 1
                if blockLength == 255 {
                    out[blockStart] = 255
                    blockStart = out.count
                    out.append(0)
                    blockLength = 0
                }
            }
        }

        keys.withUnsafeMutableBufferPointer { keyTable in
            values.withUnsafeMutableBufferPointer { valueTable in
                let mask = LZWEncoder.tableSize - 1
                keyTable.update(repeating: -1)
                emit(clearCode)

                guard var prefix = input.first.map(Int.init) else { return }
                for position in 1..<input.count {
                    let symbol = Int(input[position])
                    let key = Int32(truncatingIfNeeded: (prefix << 8) | symbol)
                    var slot = Int((UInt32(bitPattern: key) &* 2_654_435_761) >> 19) & mask
                    var found = -1
                    while true {
                        let stored = keyTable[slot]
                        if stored == key {
                            found = Int(valueTable[slot])
                            break
                        }
                        if stored == -1 { break }
                        slot = (slot + 1) & mask
                    }
                    if found >= 0 {
                        prefix = found
                        continue
                    }

                    emit(prefix)
                    if nextCode < LZWEncoder.maxCodes {
                        keyTable[slot] = key
                        valueTable[slot] = UInt16(nextCode)
                        // The decoder learns this entry one code later, so widen as soon as it is assigned.
                        if nextCode == (1 << codeSize), codeSize < 12 {
                            codeSize += 1
                        }
                        nextCode += 1
                    } else {
                        emit(clearCode)
                        keyTable.update(repeating: -1)
                        nextCode = endCode + 1
                        codeSize = minCodeSize + 1
                    }
                    prefix = symbol
                }
                emit(prefix)
            }
        }

        emit(endCode)
        if bitCount > 0 {
            out.append(UInt8(bitBuffer & 0xFF))
            blockLength += 1
            if blockLength == 255 {
                out[blockStart] = 255
                blockStart = out.count
                out.append(0)
                blockLength = 0
            }
        }
        if blockLength > 0 {
            out[blockStart] = UInt8(blockLength)
            out.append(0)
        }
        // With an empty final block, the length byte already written doubles as the terminator.
    }
}
