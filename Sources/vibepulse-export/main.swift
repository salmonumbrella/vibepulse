import Foundation
import UsageExport

guard let files = ExportFiles.standard else { exit(1) }
exit(files.run(Array(CommandLine.arguments.dropFirst())) { FileHandle.standardOutput.write($0) })
