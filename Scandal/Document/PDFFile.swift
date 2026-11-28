import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// The finished PDF, for `fileExporter`.
struct PDFFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// The PDF for the share sheet, built only when the user actually shares.
struct ShareablePDF: Transferable {
    var title: String
    var makeData: @Sendable () async -> Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .pdf) { pdf in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(pdf.title).appendingPathExtension("pdf")
            try await pdf.makeData().write(to: url)
            return SentTransferredFile(url)
        }
    }
}
