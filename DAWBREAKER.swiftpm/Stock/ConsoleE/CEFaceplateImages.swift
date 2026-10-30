// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from ConsoleE. Renamed types: see Stock/ConsoleE/PORT_NOTES.md.
import SwiftUI
import UIKit

/// Loads the faceplate picture and its parts once, then hands out cached,
/// cropped images. Each picture is decoded into memory once, up front, so
/// crops share its pixels: every button, lamp and pointer costs no extra
/// memory or decoding beyond the two pictures. A lazily decoded JPEG or PNG
/// would be decoded again whenever a new crop is drawn, which stalls the
/// plug-in's process (and the host's audio) each time a lamp lights.
@MainActor enum FaceplateImages {
    private final class BundleToken {}
    private static var cache: [String: Image] = [:]
    private static var sheets: [String: CGImage] = [:]
    private static var bases: [String: Image] = [:]

    /// The faceplate picture with every moving part lifted out.
    static func base(_ art: FaceplateArt) -> Image? {
        if let cached = bases[art.baseImage] { return cached }
        guard let image = basePicture(art) else { return nil }
        let result = Image(decorative: image, scale: FaceplateArt.scale)
        bases[art.baseImage] = result
        return result
    }

    private static var baseImages: [String: CGImage] = [:]
    private static var slices: [String: Image] = [:]

    /// One rectangle (in picture points) of the faceplate picture, for drawing
    /// it in widened slices. Crops share the decoded picture's pixels.
    static func baseSlice(_ art: FaceplateArt, _ rect: CGRect) -> Image? {
        let key = "\(art.baseImage)/\(rect.minX),\(rect.minY),\(rect.width),\(rect.height)"
        if let cached = slices[key] { return cached }
        let scale = FaceplateArt.scale
        let pixels = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
        guard let picture = basePicture(art), let crop = picture.cropping(to: pixels.integral) else { return nil }
        let image = Image(decorative: crop, scale: scale)
        slices[key] = image
        return image
    }

    /// The whole picture and its slices share one decoded copy.
    private static func basePicture(_ art: FaceplateArt) -> CGImage? {
        if let picture = baseImages[art.baseImage] { return picture }
        let picture = load(art.baseImage, "jpg")
        baseImages[art.baseImage] = picture
        return picture
    }

    static func part(_ name: String, _ art: FaceplateArt) -> Image? {
        let key = art.partsImage + "/" + name
        if let cached = cache[key] { return cached }
        if sheets[art.partsImage] == nil { sheets[art.partsImage] = load(art.partsImage, "png") }
        guard let sheet = sheets[art.partsImage], let part = art.parts[name],
              let crop = sheet.cropping(to: part.atlas) else { return nil }
        let image = Image(decorative: crop, scale: FaceplateArt.scale)
        cache[key] = image
        return image
    }

    private static func load(_ name: String, _ ext: String) -> CGImage? {
        guard let url = url(name, ext),
              let data = try? Data(contentsOf: url),
              let image = UIImage(data: data)?.cgImage else { return nil }
        return decoded(image) ?? image
    }

    /// Draws the picture into a bitmap once, so it is never decoded again.
    private static func decoded(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                        | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// The app, the AUv3 extension and the Swift Playgrounds package put
    /// resources in different bundles; look in each without assuming one.
    private static func url(_ name: String, _ ext: String) -> URL? {
        let bundles = [Bundle.main, Bundle(for: BundleToken.self)]
        for bundle in bundles {
            if let url = bundle.url(forResource: name, withExtension: ext)
                ?? bundle.url(forResource: name, withExtension: ext, subdirectory: "Faceplate") {
                return url
            }
        }
        for bundle in bundles {
            let items = (try? FileManager.default.contentsOfDirectory(at: bundle.bundleURL,
                includingPropertiesForKeys: nil)) ?? []
            for item in items where item.pathExtension == "bundle" {
                if let nested = Bundle(url: item),
                   let url = nested.url(forResource: name, withExtension: ext)
                    ?? nested.url(forResource: name, withExtension: ext, subdirectory: "Faceplate") {
                    return url
                }
            }
        }
        return nil
    }
}
