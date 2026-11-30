import Foundation

// US layout matches the existing CloudMatch keyboardLayout=en-US request.
// Native RI packet encoding is shared with the original OpenNOW iOS engine.
struct LegacyRemoteKeyboard {
    struct Key: Equatable {
        let vk: UInt16
        let scan: UInt16
        var modifiers: UInt16 = 0
    }
    static let backspace = Key(vk: 0x08, scan: 0x0e)
    static let enter = Key(vk: 0x0d, scan: 0x1c)
    static let tab = Key(vk: 0x09, scan: 0x0f)
    static let escape = Key(vk: 0x1b, scan: 0x01)
    static let shift = Key(vk: 0xa0, scan: 0x2a)
    enum Event: Equatable { case key(Key, Bool), unicode(String) }
    static func tap(_ key: Key) -> [Event] {
        if key.modifiers & 1 != 0 {
            return [.key(shift,true), .key(key,true), .key(key,false), .key(shift,false)]
        }
        return [.key(key,true), .key(key,false)]
    }
    static func ascii(_ scalar: Unicode.Scalar) -> Key? {
        let n = scalar.value
        if (65...90).contains(n) || (97...122).contains(n) {
            let upper = n >= 97 ? n-32 : n
            let scans: [UInt16] = [0x1e,0x30,0x2e,0x20,0x12,0x21,0x22,0x23,0x17,0x24,0x25,0x26,0x32,0x31,0x18,0x19,0x10,0x13,0x1f,0x14,0x16,0x2f,0x11,0x2d,0x15,0x2c]
            return Key(vk: UInt16(upper), scan: scans[Int(upper-65)], modifiers: n<97 ? 1:0)
        }
        if (48...57).contains(n) { return Key(vk: UInt16(n), scan: n==48 ? 0x0b : UInt16(n-47)) }
        if n==32 { return Key(vk:0x20,scan:0x39) }
        if n==10 || n==13 { return enter }
        if n==9 { return tab }
        let rows: [(String,String,UInt16,UInt16)] = [
            ("1","!",0x31,0x02),("2","@",0x32,0x03),("3","#",0x33,0x04),("4","$",0x34,0x05),("5","%",0x35,0x06),("6","^",0x36,0x07),("7","&",0x37,0x08),("8","*",0x38,0x09),("9","(",0x39,0x0a),("0",")",0x30,0x0b),
            ("-","_",0xbd,0x0c),("=","+",0xbb,0x0d),("[","{",0xdb,0x1a),("]","}",0xdd,0x1b),("\\","|",0xdc,0x2b),(";",":",0xba,0x27),("'","\"",0xde,0x28),("`","~",0xc0,0x29),(",","<",0xbc,0x33),(".",">",0xbe,0x34),("/","?",0xbf,0x35)]
        let s=String(scalar)
        for (plain,shifted,vk,scan) in rows { if s==plain || s==shifted { return Key(vk:vk,scan:scan,modifiers:s==shifted ? 1:0) } }
        return nil
    }
    static func events(_ text: String) -> [Event] {
        // Bound an individual keyboard callback. Never retain or log entered text.
        var out:[Event]=[]
        for scalar in text.unicodeScalars.prefix(256) {
            if let key=ascii(scalar) { out += tap(key) }
            else if scalar.value>=32 && scalar.value != 127 { out.append(.unicode(String(scalar))) }
        }
        return out
    }
    static func native(_ event: Event) -> [Data] {
        switch event {
        case .key(let k,let down): return [NvstRemoteInput.keyboard(virtualKey:k.vk,modifiers:k.modifiers,isPressed:down)]
        case .unicode(let text): return NvstRemoteInput.utf8TextPackets(forText:text).packets
        }
    }
    static func command(_ packet:Data, timestamp:UInt64) -> NvstControlCommand {
        NvstControlCommand(code:.remoteInput,payload:NvstRemoteInput.framed(packet,framing:.enveloped,sequence:0,timestampMicroseconds:timestamp))
    }
    // Same single-event framing as upstream NativeStreamInput for browser/WebRTC seats.
    static func web(_ event:Event, version:Int, timestamp:UInt64) -> Data {
        func be(_ n:UInt64,_ count:Int)->[UInt8]{ (0..<count).map{UInt8(truncatingIfNeeded:n >> ((count-1-$0)*8))} }
        switch event {
        case .key(let k,let down):
            let payload = [UInt8(down ? 3:4),0,0,0] + be(UInt64(k.vk),2) + be(UInt64(k.modifiers),2) + be(UInt64(k.scan),2) + be(timestamp,8)
            return Data(version>2 ? [0x23]+be(timestamp,8)+[0x22]+payload : payload)
        case .unicode(let text): return Data([0x22,23,0,0,0]+Array(text.utf8))
        }
    }
}
