import Foundation

@main enum LinkChecks {
    static func main() {
        var count = 0
        func check(_ condition: Bool, _ detail: String) {
            guard condition else { fatalError(detail) }
            count += 1
        }
        for (raw, expected) in [
            ("https://youtu.be/abcDEF12345", "abcDEF12345"), // names-check: synthetic provider URL
            ("https://www.youtube.com./watch?v=abcDEF12345", "abcDEF12345"), // names-check: synthetic provider URL
            ("https://m.youtube.com/shorts/abcDEF12345", "abcDEF12345"), // names-check: synthetic provider URL
            ("https://music.youtube.com/watch?v=abcDEF12345", "abcDEF12345") // names-check: synthetic provider URL
        ] {
            let url = SampleLink.url(raw)!
            check(SampleLink.videoID(url) == expected, "recognized page")
            check(SampleLink.playbackProvider(url), "provider refused before download")
            check(SampleLink.playbackPreview(url)?.absoluteString == "https://www.youtube.com/watch?v=\(expected)", "canonical preview") // names-check: synthetic provider URL
        }
        for raw in ["https://r1.googlevideo.com/videoplayback", "https://www.youtube-nocookie.com/embed/abcDEF12345", "https://youtube.com/playlist?list=broken"] { // names-check: synthetic provider URL
            check(SampleLink.playbackProvider(SampleLink.url(raw)!), "known provider host")
        }
        let canonical = "https://www.youtube.com/watch?v=abcDEF12345" // names-check: synthetic provider URL
        for raw in [
            "https://youtu.be/abcDEF12345?si=tracking&next=https://evil.example.org/", // names-check: synthetic provider URL
            "http://m.youtube.com:80/live/abcDEF12345#t=20", // names-check: synthetic provider URL
            "https://www.youtube-nocookie.com/embed/abcDEF12345", // names-check: synthetic provider URL
            "https://www.youtube.com:443/watch?v=abcDEF12345&list=abc&autoplay=1" // names-check: synthetic provider URL
        ] {
            check(SampleLink.playbackPreview(SampleLink.url(raw)!)?.absoluteString == canonical, "strip tracking, preserve only ID and HTTPS")
        }
        for raw in [
            "https://www.youtube.com.evil.example.org/watch?v=abcDEF12345", // names-check: synthetic provider URL
            "https://www.youtube.com:8443/watch?v=abcDEF12345", // names-check: synthetic provider URL
            "https://r1.googlevideo.com/videoplayback", // names-check: synthetic provider URL
            "https://youtu.be/short", // names-check: synthetic provider URL
            "https://youtu.be/abcDEF12345/other", // names-check: synthetic provider URL
            "https://www.youtube.com/watch?v=INVALID!123", // names-check: synthetic provider URL
            "https://www.youtube.com/playlist?list=abc", // names-check: synthetic provider URL
            "https://media.example.org/original.wav"
        ] {
            check(SampleLink.url(raw).flatMap(SampleLink.playbackPreview) == nil, "refuse invalid/non-playback endpoints")
        }
        for raw in ["https://media.example.org/original.wav", "https://cdn.example.org/audio.m4a?token=example", "https://storage.example.org/a.mp4"] {
            let u = SampleLink.url(raw)!
            check(!SampleLink.playbackProvider(u) && SampleLink.videoID(u) == nil, "authorized direct media")
        }
        for bad in ["https://127.0.0.1/audio.wav", "file:///secret.wav", "https://user:pass@example.org/a.mp4", "https://router.home.arpa/a.wav"] {
            check(SampleLink.url(bad) == nil, "unsafe URL")
        }
        let cases: [(String?, String, SampleLink.Kind)] = [
            ("audio/wav", "bin", .audio("wav")), ("audio/mp4", "bin", .audio("m4a")),
            ("audio/aac", "bin", .audio("aac")), ("audio/ogg", "ogg", .audio("ogg")),
            ("audio/opus", "bin", .audio("opus")), ("video/mp4", "bin", .movie("mp4")),
            ("video/quicktime", "bin", .movie("mov")), ("application/octet-stream", "mp4a", .audio("m4a")),
            ("application/octet-stream", "wav", .audio("wav")), ("text/html", "wav", .page),
            ("audio/unrecognized", "bin", .other)
        ]
        for (mime, ext, expected) in cases { check(SampleLink.kind(mime: mime, pathExtension: ext) == expected, "media MIME " + ext) }
        for (header, expected) in [
            ("RIFFxxxxWAVE", SampleLink.Kind.audio("wav")), ("RF64xxxxWAVE", .audio("wav")),
            ("FORMxxxxAIFF", .audio("aif")), ("fLaC", .audio("flac")), ("caff", .audio("caf")),
            ("OggS", .audio("ogg")), ("ID3", .audio("mp3")), ("xxxxftypM4A ", .movie("mp4")),
            ("<html>", .other), ("RIFFxxxxAVI ", .other), ("ftyp", .other)
        ] { check(SampleLink.unnamedKind(Data(header.utf8)) == expected, "unnamed file signature") }
        check(SampleLink.allowsHeaderDetection(nil) && SampleLink.allowsHeaderDetection("application/octet-stream"), "generic MIME only")
        check(!SampleLink.allowsHeaderDetection("text/html") && !SampleLink.allowsHeaderDetection("application/json"), "no HTML or JSON sniff")
        for rate in [32000.0, 44100, 48000, 96000] {
            for ch in [1,2,6,8] {
                let g = SampleLink.PCMGeometry(sampleRate: rate, channels: ch)!
                check(g.sampleRate == rate && g.bytesPerFrame == 4*ch, "preserve original")
                check(g.playbackFrames(sourceFrames: Int64(rate), at: 48000) == 48000, "one second retains duration")
                let limit: Int64 = 2_147_483_648
                check(g.maxFrames(byteLimit: limit) * Int64(g.bytesPerFrame) <= limit - 4096, "bounded PCM")
            }
        }
        for rate in [Double.nan, Double.infinity, 0, -1] { check(SampleLink.PCMGeometry(sampleRate: rate, channels: 2) == nil, "invalid rate") }
        check(SampleLink.PCMGeometry(sampleRate: 48000, channels: 0) == nil, "invalid channels")
        print("Sample link: \(count) checks passed")
    }
}
