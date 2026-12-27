import Darwin
import Foundation

// Both paths are on the same volume. After a swap the previous bundle stays
// in the staging directory until the caller has verified the installation.
let args = CommandLine.arguments
guard args.count == 3 else { exit(64) }
let staged = args[1]
let destination = args[2]
var info = stat()
if lstat(destination, &info) == 0 {
    guard info.st_mode & S_IFMT == S_IFDIR,
        let bundle = Bundle(path: destination),
        bundle.bundleIdentifier == "local.ledger.agent"
    else {
        fputs("Refusing to replace a directory or link that is not Agent.app.\n", stderr)
        exit(1)
    }
    guard renamex_np(staged, destination, UInt32(RENAME_SWAP)) == 0 else {
        perror("Swap Agent.app")
        exit(1)
    }
} else {
    guard errno == ENOENT, renamex_np(staged, destination, UInt32(RENAME_EXCL)) == 0 else {
        perror("Install Agent.app")
        exit(1)
    }
}
