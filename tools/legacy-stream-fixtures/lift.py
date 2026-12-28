#!/usr/bin/env python3
"""Lift only two archived pure declaration sections for the offline fixture executable."""
from pathlib import Path
import re
import sys

if len(sys.argv) != 3:
    raise SystemExit('usage: lift.py ARCHIVED_SOURCE_DIRECTORY OUTPUT')
source = Path(sys.argv[1]); output = Path(sys.argv[2])
metadata = (source / 'InnerTube.swift').read_text()
start = metadata.index('    struct VideoInfo: Decodable {')
end = metadata.index('    private struct PlaybackContext:', start)
extract = (source / 'Extraction.swift').read_text()
parser_start = extract.index('    class func mimeTypeCodec(')
parser_end = extract.index('\n    }', parser_start) + len('\n    }')
text = ('import Foundation\n\nclass InnerTube {\n' + metadata[start:end] + '}\n\nclass Extraction {\n'
        + extract[parser_start:parser_end] + '\n}\n')
# A loud failure is intentional if the archival declaration boundaries ever move and
# capture an active operation. A fixed allowlist, not the archived module or its package,
# is compiled; fixture URLs are inert example.invalid strings and are never opened.
assembled = [text]
for relative in ('Models/Stream.swift', 'Models/StreamQuery.swift', 'Models/Codecs.swift',
                 'Models/ITag.swift', 'Models/FileExtension.swift', 'Remote/Models/RemoteStream.swift',
                 'Extensions/Foundation.swift', 'Extensions/RegularExpression.swift', 'Errors.swift'):
    assembled.append((source / relative).read_text())
code = '\n'.join(re.sub(r'//[^\n]*', '', part) for part in assembled)
for token in ('URLSession', 'URLRequest', 'URLProtocol', 'URLSessionTask', 'URLSessionDownloadTask',
              'Data(contentsOf:', 'String(contentsOf:', 'download(', 'applySignature(', 'applyDescrambler(',
              'evaluateScript(', 'JSContext(', 'loadAdditionalVideoInfos(', 'callAPI(', 'ProviderRedirect.data('):
    if token in code:
        raise SystemExit('offline source boundary violated: ' + token)
output.write_text(text)
