// SPDX-License-Identifier: AGPL-3.0-only
@testable import DesignSystem
import SwiftUI
import UIKit
import XCTest
@testable import BARKBELL

private final class PrintedLayers: ObservableObject {
    @Published var person = false
    @Published var lettering = false
    @Published var headGuides = false
}

private struct RegisteredHead: View {
    let normalized: CGRect
    var body: some View {
        GeometryReader { box in
            Rectangle().fill(Color(red:1, green:0, blue:1))
                .frame(width:normalized.width * box.size.width,height:normalized.height * box.size.height)
                .position(x:normalized.midX * box.size.width,y:normalized.midY * box.size.height)
        }
    }
}

private struct ExerciseProof: View {
    @ObservedObject var layers: PrintedLayers
    var body: some View {
        TrainingArt.exercise("3593").scaledToFit().overlay {
            ZStack {
                RegisteredHead(normalized:CGRect(x:0.404,y:0.009,width:0.106,height:0.15))
                RegisteredHead(normalized:CGRect(x:0.495,y:0.291,width:0.108,height:0.15))
            }.opacity(layers.headGuides ? 1 : 0)
        }
    }
}

private struct CoachProof: View {
    let coach: String
    let head: CGRect
    @ObservedObject var layers: PrintedLayers
    var body: some View {
        TrainingArt.coach(coach,"care").scaledToFit().opacity(layers.person ? 1 : 0)
            .overlay { RegisteredHead(normalized:head).opacity(layers.headGuides ? 1 : 0) }
    }
}

private struct LetterProof: View {
    let words: String
    let tail: BBBalloonTail
    @ObservedObject var layers: PrintedLayers
    var body: some View {
        BBSpeechBalloon(text:Text(verbatim:words),style:.care,tail:tail).opacity(layers.lettering ? 1 : 0)
    }
}

@MainActor
final class CoachCompositionTests: XCTestCase {
    /// Only opacity changes between plates. The protected faces and real clothing are measured in native raster space.
    func testTorsoLetteringKeepsBothExpressionsReadableAtEveryEntrance() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let positions: [(BBInterruptPlacement.Edge,String)] = [
            (.topLeading,"mack"), (.bottomTrailing,"roxie"), (.topTrailing,"rocco"), (.bottomLeading,"vera")]
        for (edge,coach) in positions {
            for spanish in [false,true] {
                for long in [false,true] {
                    try await compare(scene:scene,edge:edge,coach:coach,spanish:spanish,long:long)
                }
            }
        }
    }

    private func compare(scene: UIWindowScene, edge: BBInterruptPlacement.Edge, coach: String,
                         spanish: Bool, long: Bool) async throws {
        let size = CGSize(width:spanish ? 320 : 390,height:690)
        let words = long ? (spanish ? "Respira. La siguiente serie puede esperar. Yo sigo aquí contigo." :
            "Take your breath. The next set can wait. I'm right here with you.") : (spanish ? "Respira." : "Breathe.")
        let head = TrainingArt.headBounds(coach,"care"), layers = PrintedLayers()
        let leading = edge == .topLeading || edge == .bottomLeading
        let host = UIHostingController(rootView:
            ZStack(alignment:.top) {
                Color.black
                ExerciseProof(layers:layers).frame(width:247.5,height:165)
                BBCoachInterrupt(style:.care,message:Text(verbatim:words),placement:.init(edge:edge,angle:spanish ? 5 : -4),
                    protectedTopHeight:175,portraitFace:head,onDismiss:{}) {
                    CoachProof(coach:coach,head:head,layers:layers)
                } actions: {
                    Text(verbatim:spanish ? "Siguiente serie" : "Next set").font(BBFont.balloon)
                        .frame(maxWidth:.infinity,minHeight:44).foregroundStyle(BBColor.ink).background(BBColor.lime)
                }
                .balloonContent { _ in LetterProof(words:words,tail:leading ? .topLeading : .topTrailing,layers:layers) }
            }
            .frame(width:size.width,height:size.height).environment(\.galleryReduceMotion,true)
            .environment(\.locale,Locale(identifier:spanish ? "es" : "en_US"))
            .environment(\.dynamicTypeSize,spanish ? .accessibility1 : .large).preferredColorScheme(.dark))
        host.safeAreaRegions = []
        let previous = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene:scene), controller = UIViewController()
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.addChild(host)
        controller.view.addSubview(host.view)
        host.view.frame = CGRect(origin:.zero,size:size)
        host.didMove(toParent:controller)
        host.view.layoutIfNeeded()
        defer { window.isHidden = true; previous?.makeKey() }

        func capture() -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size:size,format:format).image { _ in
                host.view.drawHierarchy(in:host.view.bounds,afterScreenUpdates:true)
            }
        }
        try await Task.sleep(for:.milliseconds(420))
        let blank = try rgba(capture())
        layers.headGuides = true
        try await Task.sleep(for:.milliseconds(110))
        let guide = try rgba(capture())
        layers.headGuides = false; layers.person = true
        try await Task.sleep(for:.milliseconds(110))
        let figure = try rgba(capture())
        layers.lettering = true
        try await Task.sleep(for:.milliseconds(110))
        let printImage = capture(), printPixels = try rgba(printImage)
        func different(_ first: [UInt8], _ second: [UInt8], _ offset: Int, _ tolerance: Int) -> Bool {
            abs(Int(first[offset]) - Int(second[offset])) > tolerance ||
            abs(Int(first[offset+1]) - Int(second[offset+1])) > tolerance ||
            abs(Int(first[offset+2]) - Int(second[offset+2])) > tolerance
        }
        var headArea = 0, changedFace = 0, overlap = 0, allInk = 0
        for i in stride(from:0,to:blank.count,by:4) {
            let protected = different(guide,blank,i,22)
            let lettered = different(printPixels,figure,i,8)
            if protected { headArea += 1; if lettered { changedFace += 1 } }
            if lettered {
                allInk += 1
                if different(figure,blank,i,18) { overlap += 1 }
            }
        }
        let label = "\(coach) \(spanish ? "ES" : "EN") \(long ? "long" : "short")"
        XCTAssertGreaterThan(headArea,1_000,label)
        XCTAssertGreaterThan(allInk,200,label)
        XCTAssertEqual(changedFace,0,label)
        if !spanish { XCTAssertGreaterThan(overlap,30,label) }
        print("COMPOSITION \(label) facePixelsChanged=\(changedFace) printedBodyOverlap=\(overlap)")
        if long || changedFace > 0 || overlap == 0 {
            let image = XCTAttachment(image:printImage)
            image.name = "09_face_" + coach + (spanish ? "_es" : "") + (long ? "" : "_short")
            image.lifetime = .keepAlways; add(image)
        }
    }

    private func rgba(_ image: UIImage) throws -> [UInt8] {
        let cg = try XCTUnwrap(image.cgImage)
        var bytes = [UInt8](repeating:0,count:cg.width * cg.height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let ctx = try XCTUnwrap(CGContext(data:buffer.baseAddress,width:cg.width,height:cg.height,
                bitsPerComponent:8,bytesPerRow:cg.width * 4,space:CGColorSpaceCreateDeviceRGB(),
                bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(cg,in:CGRect(x:0,y:0,width:cg.width,height:cg.height))
        }
        return bytes
    }
}
