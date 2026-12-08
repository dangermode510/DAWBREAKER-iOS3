# Design and interaction skill sources

The installed directories contain the original files from the Git trees below. At import, each file's Git blob ID was compared with the publisher's tree. Directory names retain the upstream skill identifiers. The owner’s earlier account copies and checksums remain in Git history.

| Skills in this repository | Publisher and revision | Upstream directory | License |
|---|---|---|---|
| Apple Design, Animation Performance, Gestures, Ask Emil, Break UI, Choreograph, Animate, SwiftUI (`write-swift`), Design Engineering | [Emil Kowalski](https://github.com/emilkowalski/skills/tree/f2a50de0df80919bea4a498af1c7d2b38bce5ebf) | `skills/<name>` | MIT, LICENSE-emil |
| Design Review (`ui-review`) | [Arlan Marat](https://github.com/arla6ka/design.how/tree/1ce5304466db2ba47a7a7524603e86df77c702bd) | `skills/ui-review` | MIT, LICENSE-design-how |
| Impeccable | [Paul Bakaus, skill-v4.13.5](https://github.com/pbakaus/impeccable/tree/f3df242207f1eeebed68e14c42966ba775019fca) | `.agents/skills/impeccable` | Apache 2.0, LICENSE-impeccable and NOTICE.md-impeccable |

Last verified 2026-12-08: every file's blob ID and mode matched the revisions above, with no extra files. Run `tools/skills/check.sh` to re-verify against the publishers' trees.

When updating, copy the complete selected upstream directories, verify their blob IDs and executable modes, and retain the license and notice files. These development resources are outside the app target.
