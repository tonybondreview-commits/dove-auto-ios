import SwiftUI
import ARKit
import SceneKit
import CoreLocation

/// Scena AR: un segnaposto rosso nella direzione dell'auto (GPS + bussola del telefono).
/// Il mondo AR è allineato a gravità e nord (x = est, -z = nord), quindi basta mettere il segnaposto
/// lungo la direzione dell'auto, a una distanza limitata perché resti visibile.
@Observable
final class ARFinder: NSObject, ARSCNViewDelegate {
    var screenPoint: CGPoint?
    var onScreen = false
    var tracking = "Muovi lentamente il telefono…"
    @ObservationIgnored weak var view: ARSCNView?
    @ObservationIgnored let pin = ARFinder.makePin()

    static var supported: Bool { ARWorldTrackingConfiguration.isSupported }

    func run(on v: ARSCNView) {
        view = v
        v.delegate = self
        v.automaticallyUpdatesLighting = true
        v.scene.rootNode.addChildNode(pin)
        pin.isHidden = true
        let c = ARWorldTrackingConfiguration()
        c.worldAlignment = .gravityAndHeading
        v.session.run(c)
    }

    func pause() { view?.session.pause() }

    /// [bearing] in gradi dal nord, [distance] in metri (dal GPS del telefono).
    func place(bearing: Double, distance: Double) {
        guard let v = view, let cam = v.session.currentFrame?.camera.transform else { return }
        let shown = Float(min(max(distance, 4), 25))
        let b = Float(bearing * .pi / 180)
        let p = cam.columns.3
        pin.position = SCNVector3(p.x + sin(b) * shown, p.y - 0.4, p.z - cos(b) * shown)
        let k = max(1, shown / 8)
        pin.scale = SCNVector3(k, k, k)
        pin.isHidden = false
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        guard let v = view, !pin.isHidden else { return }
        let top = pin.convertPosition(SCNVector3(0, 0.75, 0), to: nil)
        let pr = v.projectPoint(top)
        let size = v.bounds.size
        let pt = CGPoint(x: CGFloat(pr.x), y: CGFloat(pr.y))
        let visible = pr.z > 0 && pr.z < 1 && pt.x > 20 && pt.x < size.width - 20 && pt.y > 60 && pt.y < size.height - 140
        DispatchQueue.main.async {
            self.screenPoint = pt
            self.onScreen = visible
        }
    }

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let t: String
        switch camera.trackingState {
        case .normal: t = ""
        case .limited(.insufficientFeatures): t = "Inquadra qualcosa di più illuminato"
        case .limited(.excessiveMotion): t = "Muovi il telefono più piano"
        default: t = "Muovi lentamente il telefono…"
        }
        DispatchQueue.main.async { self.tracking = t }
    }

    private static func makePin() -> SCNNode {
        let red = UIColor(red: 0.882, green: 0.145, blue: 0.106, alpha: 1)
        let ball = SCNSphere(radius: 0.32)
        ball.firstMaterial?.diffuse.contents = red
        ball.firstMaterial?.emission.contents = red.withAlphaComponent(0.6)
        let ring = SCNTorus(ringRadius: 0.32, pipeRadius: 0.05)
        ring.firstMaterial?.diffuse.contents = UIColor.white
        let stick = SCNCylinder(radius: 0.04, height: 1.6)
        stick.firstMaterial?.diffuse.contents = UIColor.white
        let root = SCNNode()
        let ballNode = SCNNode(geometry: ball); ballNode.position.y = 0.4
        let ringNode = SCNNode(geometry: ring); ringNode.position.y = 0.4; ringNode.eulerAngles.x = .pi / 2
        let stickNode = SCNNode(geometry: stick); stickNode.position.y = -0.5
        [ballNode, ringNode, stickNode].forEach { root.addChildNode($0) }
        // la pallina guarda sempre verso il telefono
        root.constraints = [SCNBillboardConstraint()]
        return root
    }
}

struct ARCameraView: UIViewRepresentable {
    let finder: ARFinder
    func makeUIView(context: Context) -> ARSCNView {
        let v = ARSCNView(frame: .zero)
        finder.run(on: v)
        return v
    }
    func updateUIView(_ v: ARSCNView, context: Context) {}
    static func dismantleUIView(_ v: ARSCNView, coordinator: ()) { v.session.pause() }
}

struct ARFindView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var compass: PhoneCompass
    @State private var finder = ARFinder()

    private var car: CLLocationCoordinate2D? { model.position?.coordinate }

    /// Distanza, direzione assoluta (dal nord) e relativa (rispetto a dove guarda il telefono).
    private var geo: (dist: Double, bearing: Double, rel: Double?)? {
        guard let me = compass.location, let car else { return nil }
        let dist = me.distance(from: CLLocation(latitude: car.latitude, longitude: car.longitude))
        let b = FindCarView.bearing(from: me.coordinate, to: car)
        guard let h = compass.heading else { return (dist, b, nil) }
        var rel = (b - h).truncatingRemainder(dividingBy: 360)
        if rel > 180 { rel -= 360 }
        if rel < -180 { rel += 360 }
        return (dist, b, rel)
    }

    var body: some View {
        ZStack {
            ARCameraView(finder: finder).ignoresSafeArea()

            if finder.onScreen, let pt = finder.screenPoint, let g = geo {
                VStack(spacing: 2) {
                    Text("La tua auto").font(.system(size: 21, weight: .bold))
                    Text(distanceString(g.dist)).font(.system(size: 14)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.18)))
                .position(x: pt.x, y: pt.y - 44)
                .allowsHitTesting(false)
            } else if let g = geo, let rel = g.rel, !FindCarView.isNear(g.dist, compass: compass) {
                sideArrow(right: rel > 0)
            }

            VStack {
                HStack {
                    Text("Trova l'auto · AR").font(.system(size: 20, weight: .bold)).shadow(radius: 6)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 16, weight: .semibold))
                            .frame(width: 40, height: 40).background(.black.opacity(0.55), in: Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Chiudi")
                }
                .padding(.horizontal, 18).padding(.top, 8)
                if !finder.tracking.isEmpty {
                    Text(finder.tracking).font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.6), in: Capsule())
                }
                Spacer()
                bottomPill
            }
        }
        .foregroundStyle(.white)
        .onAppear { compass.start() }
        .task {
            while !Task.isCancelled {
                if let g = geo { finder.place(bearing: g.bearing, distance: g.dist) }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        .onDisappear { finder.pause() }
    }

    private func sideArrow(right: Bool) -> some View {
        HStack {
            if right { Spacer() }
            VStack(spacing: 6) {
                Image(systemName: right ? "arrow.right" : "arrow.left").font(.system(size: 26, weight: .bold))
                Text("Girati a \(right ? "destra" : "sinistra")").font(.system(size: 14, weight: .bold))
                    .multilineTextAlignment(.center)
            }
            .frame(width: 92).padding(.vertical, 12)
            .background(Color.brandRed, in: RoundedRectangle(cornerRadius: 16))
            if !right { Spacer() }
        }
        .padding(.horizontal, 10)
    }

    private var bottomPill: some View {
        HStack(spacing: 12) {
            if let g = geo {
                Text(distanceString(g.dist)).font(.system(size: 30, weight: .bold)).monospacedDigit()
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.address.isEmpty ? "La tua auto" : model.address).lineLimit(1)
                    Text(FindCarView.directionText(dist: g.dist, rel: g.rel, compass: compass)).foregroundStyle(.secondary)
                }
                .font(.system(size: 14))
            } else {
                ProgressView().tint(.white)
                Text(compass.denied ? "Consenti la posizione nelle impostazioni dell'iPhone" : "Cerco la tua posizione…")
                    .font(.system(size: 14))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(Color(white: 0.07).opacity(0.88), in: RoundedRectangle(cornerRadius: 18))
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    private func distanceString(_ m: Double) -> String {
        let (n, u) = FindCarView.distanceParts(m)
        return "\(n) \(u)"
    }
}
