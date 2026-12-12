#if os(iOS)
import UIKit
import XCTest

/// Hosted in the app: the launch storyboard must resolve its logo from the app bundle.
final class LaunchScreenStoryboardTests: XCTestCase {
    func testLaunchStoryboardLogoResolvesAndRenders() throws {
        XCTAssertNotNil(UIImage(named: "LaunchLogo"), "LaunchLogo missing from the main bundle")
        let controller = try XCTUnwrap(
            UIStoryboard(name: "LaunchScreen", bundle: .main).instantiateInitialViewController())
        let view: UIView = controller.view
        view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        let imageView = try XCTUnwrap(Self.imageViews(in: view).first, "no UIImageView in storyboard")
        XCTAssertNotNil(imageView.image, "launch UIImageView has no image")
        XCTAssertEqual(imageView.bounds.size, CGSize(width: 192, height: 168))
        let render = UIGraphicsImageRenderer(size: view.bounds.size).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: render)
        attachment.name = "launch-storyboard-render"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private static func imageViews(in view: UIView) -> [UIImageView] {
        (view as? UIImageView).map { [$0] } ?? [] + view.subviews.flatMap { imageViews(in: $0) }
    }
}
#endif
