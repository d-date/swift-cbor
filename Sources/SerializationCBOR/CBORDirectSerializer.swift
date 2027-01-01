#if Serialization && canImport(Serialization)
  import CBOR
  import Serialization

  /// The output buffer and the path of the value being written, shared by every serializer of one document.
  @usableFromInline
  final class CBOROutput {
    @usableFromInline
    enum Frame {
      case index(Int)
      /// The key's text is `bytes[start..<end]`, or `start == -1` when the key is not text.
      case key(start: Int, end: Int)
    }

    @usableFromInline
    struct State: ~Copyable {
      var bytes = GrowableSerializationBytes()
      var frames: [Frame] = []
    }

    /// Behind a pointer, because a stored property of a class is checked for overlapping access on every use, which was a third of the time of writing a document.
    @usableFromInline let state: UnsafeMutablePointer<State>

    @usableFromInline var bytes: GrowableSerializationBytes {
      @inline(__always) _read { yield state.pointee.bytes }
      @inline(__always) _modify { yield &state.pointee.bytes }
    }

    @usableFromInline var frames: [Frame] {
      @inline(__always) _read { yield state.pointee.frames }
      @inline(__always) _modify { yield &state.pointee.frames }
    }

    @usableFromInline
    init() {
      state = .allocate(capacity: 1)
      state.initialize(to: State())
    }

    deinit {
      state.deinitialize(count: 1)
      state.deallocate()
    }

    /// Everything written, with an empty map in place of a document that wrote nothing.
    @usableFromInline
    func takeBytes() -> GrowableSerializationBytes {
      if bytes.isEmpty { bytes.append(0xA0) }
      var result = GrowableSerializationBytes()
      swap(&result, &bytes)
      return result
    }

    var path: StructurePath {
      var components: [StructurePath.Component] = []
      for frame in frames {
        switch frame {
        case .index(let index) where index >= 0:
          components.append(.index(index))
        case .key(let start, let end) where start >= 0:
          let text = bytes.span.withUnsafeBufferPointer { buffer in
            String(decoding: UnsafeBufferPointer(rebasing: buffer[start..<end]), as: UTF8.self)
          }
          components.append(.stringKey(text))
        default:
          break
        }
      }
      return StructurePath(components)
    }

    func writeHead(major: UInt8, _ value: UInt64) {
      let major = major << 5
      switch value {
      case 0..<24:
        bytes.append(major | UInt8(value))
      case 24..<0x100:
        bytes.append(major | 24)
        bytes.append(UInt8(value))
      case 0x100..<0x1_0000:
        bytes.append(major | 25)
        writeBigEndian(value, byteCount: 2)
      case 0x1_0000..<0x1_0000_0000:
        bytes.append(major | 26)
        writeBigEndian(value, byteCount: 4)
      default:
        bytes.append(major | 27)
        writeBigEndian(value, byteCount: 8)
      }
    }

    func writeBigEndian(_ value: UInt64, byteCount: Int) {
      var shift = (byteCount - 1) * 8
      while shift >= 0 {
        bytes.append(UInt8(truncatingIfNeeded: value >> UInt64(shift)))
        shift -= 8
      }
    }

    func writeInteger(_ value: some BinaryInteger) {
      if value < 0 {
        writeHead(major: 1, UInt64(~value))
      } else {
        writeHead(major: 0, UInt64(value))
      }
    }

    /// Integers beyond 64 bits are bignums (§3.4.3): tag 2 for the value, tag 3 for `-1 - n`.
    func writeWideInteger(magnitude: UInt128, negative: Bool) {
      if magnitude <= UInt128(UInt64.max) {
        writeHead(major: negative ? 1 : 0, UInt64(magnitude))
        return
      }
      writeHead(major: 6, negative ? 3 : 2)
      let significant = 16 - magnitude.leadingZeroBitCount / 8
      writeHead(major: 2, UInt64(significant))
      for index in stride(from: significant - 1, through: 0, by: -1) {
        bytes.append(UInt8(truncatingIfNeeded: magnitude >> UInt128(index * 8)))
      }
    }

    /// Writes a text string.
    ///
    /// - Returns: The offset of the string's content.
    @discardableResult
    func writeText(_ span: UTF8Span) -> Int {
      writeHead(major: 3, UInt64(span.count))
      let start = bytes.count
      bytes.append(span.span.bytes)
      return start
    }

    func writeText(_ string: String) {
      writeText(string.utf8Span)
    }

    func pushFrame(_ frame: Frame) {
      frames.append(frame)
    }

    func setTopFrame(_ frame: Frame) {
      frames[frames.count - 1] = frame
    }

    func popFrame() {
      frames.removeLast()
    }

    /// The frame for the key written from `start` to the end of the output.
    func keyFrame(writtenAt start: Int) -> Frame {
      let initial = bytes.span.withUnsafeBufferPointer { $0[start] }
      guard initial >> 5 == 3 else { return .key(start: -1, end: -1) }
      let headCount: Int
      switch initial & 0x1F {
      case 0..<24: headCount = 1
      case 24: headCount = 2
      case 25: headCount = 3
      case 26: headCount = 5
      default: headCount = 9
      }
      return .key(start: start + headCount, end: bytes.count)
    }

    /// An empty map in place of a value slot that was left empty.
    func fillEmptySlot(since start: Int) {
      if bytes.count == start { bytes.append(0xA0) }
    }

    func writeEnumCasePrefix(_ name: UTF8Span) {
      bytes.append(0xA1)
      let start = writeText(name)
      pushFrame(.key(start: start, end: bytes.count))
    }
  }

  /// A value slot of a CBOR document.
  ///
  /// Serializing into it writes one data item. Integers use the shortest head, floats keep their width, bytes are a byte string, and a struct or dictionary is a map. An enum case is a one-entry map from the case name to a map of its associated values, the way SerializationJSON writes it. A container whose size is not known in advance is written with an indefinite length (RFC 8949 §3.2).
  public struct CBORDirectSerializer: CommonSerializer, ~Copyable {
    public typealias StructSerializer = DictionarySerializer

    @usableFromInline let output: CBOROutput

    @usableFromInline
    init(output: CBOROutput) {
      self.output = output
    }

    public var structurePath: StructurePath { output.path }

    public consuming func serializeNil() throws(SerializationError) {
      output.bytes.append(0xF6)
    }

    public consuming func serialize(_ bool: Bool) throws(SerializationError) {
      output.bytes.append(bool ? 0xF5 : 0xF4)
    }

    public consuming func serialize(_ value: Int) throws(SerializationError) { output.writeInteger(value) }
    public consuming func serialize(_ value: Int8) throws(SerializationError) { output.writeInteger(value) }
    public consuming func serialize(_ value: Int16) throws(SerializationError) { output.writeInteger(value) }
    public consuming func serialize(_ value: Int32) throws(SerializationError) { output.writeInteger(value) }
    public consuming func serialize(_ value: Int64) throws(SerializationError) { output.writeInteger(value) }
    public consuming func serialize(_ value: UInt) throws(SerializationError) { output.writeInteger(value) }
    public consuming func serialize(_ value: UInt8) throws(SerializationError) { output.writeInteger(value) }
    public consuming func serialize(_ value: UInt16) throws(SerializationError) { output.writeInteger(value) }
    public consuming func serialize(_ value: UInt32) throws(SerializationError) { output.writeInteger(value) }
    public consuming func serialize(_ value: UInt64) throws(SerializationError) { output.writeInteger(value) }

    public consuming func serialize(_ value: Int128) throws(SerializationError) {
      if value < 0 {
        output.writeWideInteger(magnitude: UInt128(~value), negative: true)
      } else {
        output.writeWideInteger(magnitude: UInt128(value), negative: false)
      }
    }

    public consuming func serialize(_ value: UInt128) throws(SerializationError) {
      output.writeWideInteger(magnitude: value, negative: false)
    }

    public consuming func serialize(_ value: Float) throws(SerializationError) {
      output.bytes.append(0xFA)
      output.writeBigEndian(UInt64(value.bitPattern), byteCount: 4)
    }

    #if !((os(macOS) || targetEnvironment(macCatalyst)) && arch(x86_64))
      public consuming func serialize(_ value: Float16) throws(SerializationError) {
        output.bytes.append(0xF9)
        output.writeBigEndian(UInt64(value.bitPattern), byteCount: 2)
      }
    #endif

    public consuming func serialize(_ value: Double) throws(SerializationError) {
      output.bytes.append(0xFB)
      output.writeBigEndian(value.bitPattern, byteCount: 8)
    }

    public consuming func serialize(_ string: String) throws(SerializationError) {
      output.writeText(string)
    }

    public consuming func serializeString(_ span: UTF8Span) throws(SerializationError) {
      output.writeText(span)
    }

    public consuming func beginBytes(byteCount: Int?) throws(SerializationError) -> BytesSerializer {
      if let byteCount {
        precondition(byteCount >= 0, "Negative byte count")
        output.writeHead(major: 2, UInt64(byteCount))
      }
      return BytesSerializer(output: output, declared: byteCount)
    }

    public consuming func beginStruct(fieldCount: Int?) throws(SerializationError) -> DictionarySerializer {
      try beginMap(count: fieldCount)
    }

    public consuming func beginDictionary(pairCount: Int?) throws(SerializationError) -> DictionarySerializer {
      try beginMap(count: pairCount)
    }

    public consuming func beginArray(elementCount: Int?) throws(SerializationError) -> ArraySerializer {
      if let elementCount {
        precondition(elementCount >= 0, "Negative element count")
        output.writeHead(major: 4, UInt64(elementCount))
      } else {
        output.bytes.append(0x9F)
      }
      output.pushFrame(.index(-1))
      return ArraySerializer(output: output, declared: elementCount ?? -1)
    }

    public consuming func serializeEnumCase(_ name: UTF8Span) throws(SerializationError) {
      output.writeEnumCasePrefix(name)
      output.bytes.append(0xA0)
      output.popFrame()
    }

    public consuming func beginEnumCase(_ field: some SerializationField, associatedValueCount: Int) throws(SerializationError) -> DictionarySerializer {
      field.withUTF8Span { output.writeEnumCasePrefix($0) }
      return try beginMap(count: associatedValueCount, closesEnumCase: true)
    }

    public consuming func beginEnumCase(_ name: UTF8Span, associatedValueCount: Int) throws(SerializationError) -> DictionarySerializer {
      output.writeEnumCasePrefix(name)
      return try beginMap(count: associatedValueCount, closesEnumCase: true)
    }

    private func beginMap(count: Int?, closesEnumCase: Bool = false) throws(SerializationError) -> DictionarySerializer {
      if let count {
        precondition(count >= 0, "Negative entry count")
        output.writeHead(major: 5, UInt64(count))
      } else {
        output.bytes.append(0xBF)
      }
      output.pushFrame(.key(start: -1, end: -1))
      return DictionarySerializer(output: output, declared: count ?? -1, closesEnumCase: closesEnumCase)
    }
  }

  extension CBORDirectSerializer {
    private static func checkCount(_ written: Int, declared: Int, path: StructurePath) throws(SerializationError) {
      if declared >= 0 && written != declared {
        throw .custom("Declared \(declared) items but wrote \(written)", at: path)
      }
    }

    /// The entries of a struct, a dictionary, or the associated values of an enum case.
    public struct DictionarySerializer: CommonDictionarySerializer, CommonStructSerializer, ~Copyable {
      public typealias KeySerializer = CBORDirectSerializer
      public typealias ValueSerializer = CBORDirectSerializer

      let output: CBOROutput
      let declared: Int
      let closesEnumCase: Bool
      var written = 0
      var pendingSlot = -1
      var awaitingValue = false

      init(output: CBOROutput, declared: Int, closesEnumCase: Bool) {
        self.output = output
        self.declared = declared
        self.closesEnumCase = closesEnumCase
      }

      public var structurePath: StructurePath { output.path }

      private mutating func beginEntry() throws(SerializationError) {
        if awaitingValue { throw .custom("keySerializer() was not followed by valueSerializer()", at: output.path) }
        settle()
        if declared >= 0 && written >= declared {
          throw .custom("More than the declared \(declared) entries", at: output.path)
        }
        written += 1
      }

      private mutating func settle() {
        if pendingSlot >= 0 {
          output.fillEmptySlot(since: pendingSlot)
          pendingSlot = -1
        }
      }

      public mutating func keySerializer() throws(SerializationError) -> CBORDirectSerializer {
        try beginEntry()
        output.setTopFrame(.key(start: -1, end: -1))
        awaitingValue = true
        pendingSlot = output.bytes.count
        return CBORDirectSerializer(output: output)
      }

      public mutating func valueSerializer() throws(SerializationError) -> CBORDirectSerializer {
        guard awaitingValue else { throw .custom("valueSerializer() must follow keySerializer()", at: output.path) }
        awaitingValue = false
        let keyStart = pendingSlot
        settle()
        output.setTopFrame(output.keyFrame(writtenAt: keyStart))
        pendingSlot = output.bytes.count
        return CBORDirectSerializer(output: output)
      }

      public mutating func valueSerializer(forKey key: UTF8Span) throws(SerializationError) -> CBORDirectSerializer {
        try beginEntry()
        let start = output.writeText(key)
        output.setTopFrame(.key(start: start, end: output.bytes.count))
        pendingSlot = output.bytes.count
        return CBORDirectSerializer(output: output)
      }

      public consuming func finish() throws(SerializationError) {
        if awaitingValue { throw .custom("keySerializer() was not followed by valueSerializer()", at: output.path) }
        settle()
        if declared < 0 {
          output.bytes.append(0xFF)
        } else if written != declared {
          throw .custom("Declared \(declared) entries but wrote \(written)", at: output.path)
        }
        output.popFrame()
        if closesEnumCase { output.popFrame() }
      }
    }

    public struct ArraySerializer: CommonArraySerializer, ~Copyable {
      public typealias ElementSerializer = CBORDirectSerializer

      let output: CBOROutput
      let declared: Int
      var written = 0
      var pendingSlot = -1

      init(output: CBOROutput, declared: Int) {
        self.output = output
        self.declared = declared
      }

      public var structurePath: StructurePath { output.path }

      public mutating func elementSerializer() throws(SerializationError) -> CBORDirectSerializer {
        if pendingSlot >= 0 {
          output.fillEmptySlot(since: pendingSlot)
        }
        if declared >= 0 && written >= declared {
          throw .custom("More than the declared \(declared) elements", at: output.path)
        }
        output.setTopFrame(.index(written))
        written += 1
        pendingSlot = output.bytes.count
        return CBORDirectSerializer(output: output)
      }

      public consuming func finish() throws(SerializationError) {
        if pendingSlot >= 0 {
          output.fillEmptySlot(since: pendingSlot)
        }
        if declared < 0 {
          output.bytes.append(0xFF)
        } else if written != declared {
          throw .custom("Declared \(declared) elements but wrote \(written)", at: output.path)
        }
        output.popFrame()
      }
    }

    /// A byte string written in pieces.
    ///
    /// With no byte count up front, the pieces are gathered first.
    public struct BytesSerializer: CommonBytesSerializer, ~Copyable {
      let output: CBOROutput
      let declared: Int?
      var written = 0
      var gathered: [UInt8] = []

      init(output: CBOROutput, declared: Int?) {
        self.output = output
        self.declared = declared
      }

      public mutating func serialize(_ byte: UInt8) throws(SerializationError) {
        written += 1
        if declared == nil {
          gathered.append(byte)
        } else {
          output.bytes.append(byte)
        }
      }

      public mutating func serialize(_ bytes: RawSpan) throws(SerializationError) {
        written += bytes.byteCount
        if declared == nil {
          bytes.withUnsafeBytes { gathered.append(contentsOf: $0) }
        } else {
          output.bytes.append(bytes)
        }
      }

      public consuming func finish() throws(SerializationError) {
        if let declared {
          if written != declared {
            throw .custom("Declared \(declared) bytes but wrote \(written)", at: output.path)
          }
        } else {
          output.writeHead(major: 2, UInt64(gathered.count))
          gathered.withUnsafeBytes { output.bytes.append(RawSpan(_unsafeBytes: $0)) }
        }
      }
    }
  }
#endif
