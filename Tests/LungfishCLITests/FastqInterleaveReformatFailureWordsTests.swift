// FastqInterleaveReformatFailureWordsTests.swift - `fastq interleave` leads with its own words when reformat stops
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishCLI

/// INTERLEAVE-CUT-RECORD-REFORMAT-WORDS (S3). The pair check reads both files whole and refuses a pair that does not
/// match, but a record cut short, or a gzip file that does not decompress, reaches BBTools reformat, which stops with its
/// own Java words. The command said "reformat.sh interleave failed:" and then the whole stderr, which starts with a java
/// command line and ends on a stack frame. It now leads with its own words, names the two files, says what to check and
/// quotes the one line of the tool's message that says what it found.
///
/// The stand-in below is the stderr that reformat 40.02 printed in the managed bbtools environment for an R2 whose last
/// quality line is cut short (4 qualities for 10 bases), with the paths shortened. No tool runs here.
final class FastqInterleaveReformatFailureWordsTests: XCTestCase {
    static let cutRecordStderr = """
        java -ea -Xmx300m -Xms300m -cp /Users/someone/.lungfish/conda/envs/bbtools/opt/bbmap-40.02-0/current/ jgi.ReformatReads in1=/data/S_R1.fastq in2=/data/S_R2.fastq out=/data/out.fastq
        Executing jgi.ReformatReads [in1=/data/S_R1.fastq, in2=/data/S_R2.fastq, out=/data/out.fastq]

        Set INTERLEAVED to false
        Input is being processed as paired
        Writing interleaved.
        java.lang.Exception:
        Mismatch between length of bases and qualities for read 2 (id=r3/2).
        # qualities=4, # bases=10
        This can be bypassed with the flag 'tossbrokenreads' or 'nullifybrokenquality'
        \tat shared.KillSwitch.kill(KillSwitch.java:129)
        \tat stream.Read.validateQualityLength(Read.java:244)
        \tat stream.ConcurrentGenericReadInputStream$ReadThread.run(ConcurrentGenericReadInputStream.java:749)
        """

    static let leadingWords = "The reads of S_R1.fastq and S_R2.fastq could not be interleaved. "
        + "A record may be cut short or a gzip file may be damaged, so check that both files are complete. "
        + "Any output file left behind is incomplete, so delete it before you run this again."

    /// A cut record leads with the command's words, which name both files, and quotes the line that says which read was
    /// cut. The last line of reformat's stderr is a stack frame, and the line that follows the exception's header is the one
    /// that says what it found.
    func testACutRecordLeadsWithTheCommandsWordsAndQuotesTheLineThatSaysWhatWasFound() {
        let words = FastqInterleaveSubcommand.reformatFailureWords(
            in1: "/data/S_R1.fastq", in2: "/data/S_R2.fastq", stderr: Self.cutRecordStderr
        )
        XCTAssertEqual(
            words,
            Self.leadingWords + " BBTools reformat said \"Mismatch between length of bases and qualities for read 2 (id=r3/2)\"."
        )
        XCTAssertFalse(words.contains("reformat.sh interleave failed"), words)
        XCTAssertFalse(words.contains("java -ea"), words)
        XCTAssertFalse(words.contains("\tat "), words)
    }

    /// W4-5 review SF2. A truncated gzip file makes reformat print `Error: truncated or corrupt input for '<file>'; data may
    /// be incomplete.` first. A pairing assertion follows that is only a consequence and points at `repair.sh`, which LGE does
    /// not offer. The quote is the error line, which names the cause and the file. The stand-in is the stderr that reformat
    /// 40.02 printed for a 40-byte cut of an R1 gzip file paired with a whole R2 (the real command on that pair quoted the
    /// `repair.sh` line before the fix), with the paths shortened and the stack cut to its first frame.
    func testATruncatedGzipQuotesTheErrorLineAndNotTheLastLine() {
        let stderr = """
            java -ea -Xmx300m -Xms300m -cp /Users/someone/.lungfish/conda/envs/bbtools/opt/bbmap-40.02-0/current/ jgi.ReformatReads in1=/data/S_R1.fastq.gz in2=/data/S_R2.fastq.gz out=/data/out.fastq
            Executing jgi.ReformatReads [in1=/data/S_R1.fastq.gz, in2=/data/S_R2.fastq.gz, out=/data/out.fastq]

            Set INTERLEAVED to false
            Input is being processed as paired
            Writing interleaved.
            Error: truncated or corrupt input for '/data/S_R1.fastq.gz'; data may be incomplete.
            java.lang.AssertionError:
            There appear to be different numbers of reads in the paired input files.
            The pairing may have been corrupted by an upstream process.  It may be fixable by running repair.sh.
            \tat stream.ConcurrentGenericReadInputStream.pair(ConcurrentGenericReadInputStream.java:554)
            """
        let words = FastqInterleaveSubcommand.reformatFailureWords(
            in1: "/data/S_R1.fastq.gz", in2: "/data/S_R2.fastq.gz", stderr: stderr
        )
        XCTAssertTrue(
            words.hasSuffix("BBTools reformat said \"Error: truncated or corrupt input for '/data/S_R1.fastq.gz'; data may be incomplete\"."),
            words
        )
        XCTAssertFalse(words.contains("repair.sh"), words)
    }

    /// A message of one line is quoted as it is. The text is an invented stand-in for a Java exception on one line, and not
    /// measured output, since reformat 40.02 prints the `Error:` line above for a damaged gzip file.
    func testAMessageOfOneLineIsQuotedAsItIs() {
        let stderr = "Exception in thread \"Thread-3\" java.lang.RuntimeException: java.io.EOFException: Unexpected end of ZLIB input stream\n"
            + "\tat stream.ReadStreamByteBuffer.run(ReadStreamByteBuffer.java:44)\n"
        let words = FastqInterleaveSubcommand.reformatFailureWords(
            in1: "/data/S_R1.fastq.gz", in2: "/data/S_R2.fastq.gz", stderr: stderr
        )
        XCTAssertTrue(words.hasPrefix("The reads of S_R1.fastq.gz and S_R2.fastq.gz could not be interleaved. "), words)
        XCTAssertTrue(
            words.hasSuffix("BBTools reformat said \"Exception in thread \"Thread-3\" java.lang.RuntimeException: java.io.EOFException: Unexpected end of ZLIB input stream\"."),
            words
        )
    }

    /// A tool that printed nothing leaves the command's words alone.
    func testAToolThatSaidNothingLeavesOnlyTheCommandsWords() {
        let words = FastqInterleaveSubcommand.reformatFailureWords(in1: "/data/S_R1.fastq", in2: "/data/S_R2.fastq", stderr: " \n\n")
        XCTAssertEqual(words, Self.leadingWords)
    }
}
