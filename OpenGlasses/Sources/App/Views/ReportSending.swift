import MessageUI
import SwiftUI
import UIKit

// The only three things that open over the report screen (Plan NO). Each one needs a tap, and each
// is made from a value `ReportScreenModel` gave out after checking the rules.

/// Mail, filled in with the report attached. The attachment is handed over as data, so nothing is
/// written for it. iOS never sends an email by itself: the person presses Send.
struct ReportScreenMail: UIViewControllerRepresentable {
    let email: ReportEmail
    let onFinish: (DiagnosticsEmailOutcome) -> Void

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.mailComposeDelegate = context.coordinator
        controller.setToRecipients(email.recipients)
        controller.setSubject(email.subject)
        controller.setMessageBody(email.message, isHTML: false)
        controller.addAttachmentData(email.attachment, mimeType: "text/plain", fileName: email.fileName)
        return controller
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        private let onFinish: (DiagnosticsEmailOutcome) -> Void

        init(onFinish: @escaping (DiagnosticsEmailOutcome) -> Void) {
            self.onFinish = onFinish
        }

        func mailComposeController(_ controller: MFMailComposeViewController,
                                   didFinishWith result: MFMailComposeResult,
                                   error: Error?) {
            onFinish(DiagnosticsEmailOutcome.mail(result: result.rawValue, error: error))
        }
    }
}

/// The share sheet, with the report's one short-lived file.
struct ReportScreenShareSheet: UIViewControllerRepresentable {
    let file: ReportFileToSend
    /// iOS has asked for the file, for whatever the person picked.
    let onTaken: () -> Void
    /// iOS has finished with the file, however it went.
    let onFinish: (StagedExportCoordinator.ShareOutcome) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let item = ReportShareItem(file: file, onTaken: onTaken)
        let controller = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, error in
            if completed {
                onFinish(.completed)
            } else {
                onFinish(error == nil ? .cancelled : .failed)
            }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The report's file, which says when iOS asks for it. Until then nothing can be copying it.
final class ReportShareItem: ProtectedExportActivityItem {
    private let onTaken: () -> Void

    init(file: ReportFileToSend, onTaken: @escaping () -> Void) {
        self.onTaken = onTaken
        super.init(fileURL: file.url, displayName: file.title)
    }

    override func activityViewController(_ controller: UIActivityViewController,
                                         itemForActivityType type: UIActivity.ActivityType?) -> Any? {
        if type != nil { onTaken() }
        return super.activityViewController(controller, itemForActivityType: type)
    }
}

/// *Save to Files*, which copies the report's one short-lived file to where the person chooses.
struct ReportScreenSavePicker: UIViewControllerRepresentable {
    let file: ReportFileToSend
    let onFinish: (StagedExportCoordinator.ShareOutcome) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [file.url], asCopy: true)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onFinish: (StagedExportCoordinator.ShareOutcome) -> Void

        init(onFinish: @escaping (StagedExportCoordinator.ShareOutcome) -> Void) {
            self.onFinish = onFinish
        }

        /// Called with the copy's new place, once it's there.
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onFinish(.completed)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onFinish(.cancelled)
        }
    }
}
