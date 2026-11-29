import Foundation
import CoreMedia
import CoreVideo
import VideoToolbox

public final class NvstVideoToolboxDecoder: @unchecked Sendable {
    public enum DecoderError: LocalizedError {
        case missingParameterSets, requested444NotDelivered, unsupported444Hardware, output444NotPreserved, hardwareRequired, formatDescriptionFailed, decodeFailed(OSStatus)
        public var errorDescription:String? { switch self {case .missingParameterSets:return "Waiting for H.264 SPS/PPS and keyframe.";case .decodeFailed(let status):return "H.264 VideoToolbox error \(status).";default:return "Unsupported H.264 output format."} }
    }
    public static let clockRate:Int32=90000
    let requiresTenBit444=false
    private let lock=NSLock(), statsLock=NSLock()
    private var submitted: UInt64=0, decoded: UInt64=0, rejected: UInt64=0
    private var lastStatus: OSStatus=0, lastFailure: String="none"
    var diagnostics: (submitted: UInt64, decoded: UInt64, rejected: UInt64, status: OSStatus, failure: String) {
        statsLock.legacyWithLock { (submitted,decoded,rejected,lastStatus,lastFailure) }
    }
    private func noteFailure(_ stage: String, _ code: OSStatus) {
        statsLock.legacyWithLock { rejected &+= 1; lastStatus=code; lastFailure=stage }
    }
    private var session:VTDecompressionSession?,format:CMVideoFormatDescription?,sets=NvstElementaryStream.ParameterSets(), waiting=true
    public var onPixelBuffer: (@Sendable(CVPixelBuffer,CMTime,Bool)->Void)?
    public var onDecodeCompleted: (@Sendable(UInt32,Bool)->Void)?
    public var onFatalFormatFailure: (@Sendable(String)->Void)?
    public init(){}
    public func invalidate(){ lock.lock();defer{lock.unlock()};reset() }
    private func reset(){ if let current=session{VTDecompressionSessionWaitForAsynchronousFrames(current);VTDecompressionSessionInvalidate(current)};session=nil;format=nil;waiting=true }
    public func decode(_ unit:NvstAccessUnit)throws->Bool{
        lock.lock();defer{lock.unlock()}
        let prepared=NvstElementaryStream.prepare(unit.bytes,codec:.h264)
        var updated=sets
        if !prepared.parameterSets.sequenceParameterSets.isEmpty {updated.sequenceParameterSets=prepared.parameterSets.sequenceParameterSets}
        if !prepared.parameterSets.pictureParameterSets.isEmpty {updated.pictureParameterSets=prepared.parameterSets.pictureParameterSets}
        if updated != sets {reset();sets=updated}
        guard !prepared.sample.isEmpty else{return false}
        guard !waiting || unit.isKeyframe,sets.isComplete else{throw DecoderError.missingParameterSets}
        if session==nil {
            guard let sps=sets.sequenceParameterSets.first,let pps=sets.pictureParameterSets.first else{throw DecoderError.missingParameterSets}
            var desc:CMFormatDescription?
            let status=sps.withUnsafeBytes{ (s:UnsafeRawBufferPointer) in pps.withUnsafeBytes{ (p:UnsafeRawBufferPointer) -> OSStatus in
                let pointers=[s.bindMemory(to:UInt8.self).baseAddress!,p.bindMemory(to:UInt8.self).baseAddress!]
                let sizes=[sps.count,pps.count]
                return CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator:kCFAllocatorDefault,parameterSetCount:2,parameterSetPointers:pointers,parameterSetSizes:sizes,nalUnitHeaderLength:4,formatDescriptionOut:&desc)
            }}
            guard status==noErr,let d=desc else{noteFailure("format description",status);throw DecoderError.formatDescriptionFailed}
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelBufferMetalCompatibilityKey as String: true]
            var created:VTDecompressionSession?
            let rc=VTDecompressionSessionCreate(allocator:kCFAllocatorDefault,formatDescription:d,decoderSpecification:nil,imageBufferAttributes:attrs as CFDictionary,outputCallback:nil,decompressionSessionOut:&created)
            guard rc==noErr,let c=created else{noteFailure("create decompression session",rc);throw DecoderError.decodeFailed(rc)}
            VTSessionSetProperty(c,key:kVTDecompressionPropertyKey_RealTime,value:kCFBooleanTrue)
            session=c;format=d
        }
        guard let active=session,let description=format else{throw DecoderError.missingParameterSets}
        let data=prepared.sample;var block:CMBlockBuffer?,sample:CMSampleBuffer?
        var rc=CMBlockBufferCreateWithMemoryBlock(allocator:kCFAllocatorDefault,memoryBlock:nil,blockLength:data.count,blockAllocator:kCFAllocatorDefault,customBlockSource:nil,offsetToData:0,dataLength:data.count,flags:0,blockBufferOut:&block)
        guard rc==noErr,let b=block else{noteFailure("allocate block",rc);throw DecoderError.decodeFailed(rc)}
        rc=data.withUnsafeBytes{ CMBlockBufferReplaceDataBytes(with:$0.baseAddress!,blockBuffer:b,offsetIntoDestination:0,dataLength:data.count) }
        guard rc==noErr else{noteFailure("copy sample",rc);throw DecoderError.decodeFailed(rc)}
        var timing=CMSampleTimingInfo(duration:.invalid,presentationTimeStamp:CMTime(value:CMTimeValue(unit.rtpTimestamp),timescale:Self.clockRate),decodeTimeStamp:.invalid),size=data.count
        rc=CMSampleBufferCreateReady(allocator:kCFAllocatorDefault,dataBuffer:b,formatDescription:description,sampleCount:1,sampleTimingEntryCount:1,sampleTimingArray:&timing,sampleSizeEntryCount:1,sampleSizeArray:&size,sampleBufferOut:&sample)
        guard rc==noErr,let sb=sample else{noteFailure("create sample",rc);throw DecoderError.decodeFailed(rc)}
        var flags=VTDecodeInfoFlags();let index=unit.frameIndex,key=unit.isKeyframe
        statsLock.legacyWithLock { submitted &+= 1 }
        rc=VTDecompressionSessionDecodeFrame(active,sampleBuffer:sb,flags:[._EnableAsynchronousDecompression],infoFlagsOut:&flags,outputHandler:{[weak self] status,_,image,pts,_ in
            guard let self=self else{return};let ok=status==noErr && image != nil
            if let image=image,ok{
                self.statsLock.legacyWithLock { self.decoded &+= 1 }
                self.onPixelBuffer?(image,pts,key)
            } else { self.noteFailure(image == nil && status == noErr ? "no output buffer" : "decode callback",status) };self.onDecodeCompleted?(index,ok)
        })
        guard rc==noErr else{noteFailure("submit decode",rc);reset();throw DecoderError.decodeFailed(rc)};waiting=false;return true
    }
}
