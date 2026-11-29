// SPDX-License-Identifier: AGPL-3.0-only
import MessageUI
import SwiftUI
import UIKit

/// The system mail composer filled with a `SupportMail` draft. Present it only when `canSend`; otherwise open the
/// draft's `mailtoURL`.
struct SupportMailView: UIViewControllerRepresentable {
    let mail: SupportMail
    let done: () -> Void

    static var canSend: Bool { MFMailComposeViewController.canSendMail() }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let composer = MFMailComposeViewController()
        composer.setToRecipients([mail.to])
        composer.setSubject(mail.subject)
        composer.setMessageBody(mail.body, isHTML: false)
        composer.mailComposeDelegate = context.coordinator
        return composer
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let done: () -> Void
        init(done: @escaping () -> Void) { self.done = done }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult,
                                   error: Error?) { done() }
    }
}
