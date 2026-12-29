import Foundation

// All metadata here is invented. Every URL is inert example.invalid and is never opened.
// No network/client/player source or signature logic is compiled into this lab.
var passed = 0, failed = 0
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    if condition() { passed += 1; print("PASS \(label)") }
    else { failed += 1; print("FAIL \(label)") }
}
func format(_ id: Int, _ mime: String, url: Bool = true, bitrate: Int = 128000) -> [String: Any] {
    var row: [String: Any] = ["itag":id, "mimeType":mime, "bitrate":bitrate]
    if url { row["url"] = "https://example.invalid/synthetic-\(id).media" }
    return row
}
let aac = "audio/mp4; codecs=\"mp4a.40.2\""
let opus = "audio/webm; codecs=\"opus\""
let movie = "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\""
let onlyVideo = "video/mp4; codecs=\"avc1.42001E\""
func decode(_ response: [String: Any]) throws -> InnerTube.VideoInfo {
    try JSONDecoder().decode(InnerTube.VideoInfo.self, from: JSONSerialization.data(withJSONObject: response))
}
func declared(_ rows: [[String: Any]], adaptive: Bool = true) throws -> [Stream] {
    let info = try decode(["playabilityStatus":["status":"OK"],"streamingData":[adaptive ? "adaptiveFormats":"formats": rows]])
    let format = (info.streamingData?.formats ?? []) + (info.streamingData?.adaptiveFormats ?? [])
    // Same format construction and failure-dropping semantics as the archived provider source file.
    return format.compactMap { try? Stream(format: $0) }
}
func oldChoice(_ streams: [Stream]) -> Stream? {
    // Verbatim selection expressions from historical app wrapper; no download invoked.
    let audio = streams.filterAudioOnly().filter { $0.fileExtension == .m4a }
    let progressive = streams.filterVideoAndAudio().filter { $0.fileExtension == .mp4 && $0.isNativelyPlayable }
    return audio.highestAudioBitrateStream() ?? progressive.lowestResolutionStream()
}
func failsDecode(_ value: [String: Any]) -> Bool {
    do { _ = try decode(value); return false } catch { return true }
}

do {
    let direct = try declared([format(140, aac)])
    check(direct.count == 1 && direct[0].includesAudioTrack && direct[0].isNativelyPlayable && direct[0].url.host == "example.invalid", "ordinary declared AAC metadata parsed (not fetched)")
    check(oldChoice(direct)?.itag.itag == 140, "declared AAC passes old app format filter")
    let progressive = try declared([format(18, movie)], adaptive:false)
    check(oldChoice(progressive)?.itag.itag == 18, "declared progressive metadata passes old fallback")
    let mixed = try declared([format(18, movie),format(140, aac)])
    check(oldChoice(mixed)?.itag.itag == 140, "audio-only has preference over progressive")
    let webm = try declared([format(251, opus)])
    check(webm.count == 1 && webm[0].includesAudioTrack && webm[0].fileExtension == .webm, "recognized declared WebM audio parsed")
    check(oldChoice(webm) == nil, "old app filter rejects recognized WebM-only response")
    let videoOnly = try declared([format(133, onlyVideo)])
    check(videoOnly.count == 1 && !videoOnly[0].includesAudioTrack && oldChoice(videoOnly) == nil, "video-only response not a candidate")
    let noURL = try declared([format(140,aac,url:false)])
    check(noURL.isEmpty && oldChoice(noURL) == nil, "missing explicitly declared URL drops format")
    let unknownTag = try declared([format(90001,aac)])
    check(unknownTag.isEmpty && oldChoice(unknownTag) == nil, "unknown format identifier drops format")
    let malformedMime = try declared([format(140,"audio/mp4")])
    check(malformedMime.isEmpty, "MIME without expected codec declaration drops format")
    let emptyCodec = try declared([format(140,"audio/mp4; codecs=\"\"")])
    check(emptyCodec.isEmpty, "empty codec declaration drops format")
    let droppedAndValid = try declared([format(90001,aac),format(140,aac)])
    check(droppedAndValid.count == 1 && oldChoice(droppedAndValid)?.itag.itag == 140, "invalid entry dropped while valid sibling remains")
    let unexpected = try declared([format(140,"audio/mp4; codecs=\"unrecognized\"")])
    check(unexpected.count == 1 && !unexpected[0].isNativelyPlayable && oldChoice(unexpected) != nil, "old audio-only filter may select declared unknown codec despite native-playability false")
    let nominal = try declared([format(140,aac,bitrate:240000),format(141,aac,bitrate:64000)])
    check(oldChoice(nominal)?.itag.itag == 141, "old quality ordering follows static identifier rating, not supplied bitrate")
    let absent = try decode([:])
    check(absent.streamingData == nil, "absent streaming metadata decodes as nil")
    let empty = try decode(["streamingData":["formats":[]]])
    check(empty.streamingData?.formats?.isEmpty == true && empty.streamingData?.adaptiveFormats == nil, "empty streaming lists produce no declared media")
    let blocked = try decode(["playabilityStatus":["status":"LOGIN_REQUIRED","reason":"synthetic denial"]])
    check(blocked.playabilityStatus?.status == "LOGIN_REQUIRED" && blocked.streamingData == nil, "declared restricted response retained as error metadata (no access attempted)")
    let manifestOnly = try decode(["streamingData":["hlsManifestUrl":"https://example.invalid/synthetic.manifest"]])
    check(manifestOnly.streamingData?.formats == nil && manifestOnly.streamingData?.adaptiveFormats == nil, "manifest-only metadata does not declare direct media rows; no manifest opened")
    check(failsDecode(["streamingData":["formats":[["mimeType":aac,"url":"https://example.invalid/a"]]]]), "missing required format identifier fails JSON decoding")
    check(failsDecode(["streamingData":["formats":[["itag":140,"url":"https://example.invalid/a"]]]]), "missing required MIME fails JSON decoding")
    check(failsDecode(["streamingData":["formats":[["itag":"140","mimeType":aac,"url":"https://example.invalid/a"]]]]), "incorrect JSON type for format identifier fails JSON decoding")
    check(failsDecode(["streamingData":["formats":[format(140,aac),["itag":141]]]]), "structurally malformed sibling fails whole metadata response")
    check(failsDecode(["videoDetails":["videoId":"synthetic"],"streamingData":["formats":[format(140,aac)]]]), "incomplete present nested video details can fail response decoding despite media row")
    do { _ = try JSONDecoder().decode(InnerTube.VideoInfo.self, from: Data("not JSON".utf8)); check(false,"non-JSON response rejected") } catch { check(true,"non-JSON response rejected") }
} catch { check(false,"unexpected fixture error: \(error)") }
print("OFFLINE PLAYER METADATA ONLY: \(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
