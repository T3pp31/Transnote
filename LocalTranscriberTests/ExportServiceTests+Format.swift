import XCTest

@testable import LocalTranscriber

extension ExportServiceTests {
    func testTXTExportReturnsFullTextOnly() throws {
        let content = try exportService.content(for: sampleTranscript, format: .txt)
        XCTAssertEqual(content, "こんにちは世界")
    }

    func testMarkdownExportIncludesHeaderAndSegments() throws {
        let content = try exportService.content(for: sampleTranscript, format: .markdown)
        XCTAssertTrue(content.contains("# Transcript: meeting.wav"))
        XCTAssertTrue(content.contains("## Full Text"))
        XCTAssertTrue(content.contains("## Segments"))
        XCTAssertTrue(content.contains("こんにちは世界"))
        XCTAssertTrue(content.contains("[00:00:00.000 --> 00:00:01.500] こんにちは"))
    }

    func testJSONExportIsValidAndRoundTrips() throws {
        // computed property のため、比較対象は同じインスタンスを保持する。
        let transcript = sampleTranscript
        let content = try exportService.content(for: transcript, format: .json)
        let data = content.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Transcript.self, from: data)
        XCTAssertEqual(decoded.id, transcript.id)
        XCTAssertEqual(decoded.sourceFileName, transcript.sourceFileName)
        XCTAssertEqual(decoded.language, transcript.language)
        XCTAssertEqual(decoded.fullText, transcript.fullText)
        XCTAssertEqual(decoded.segments.count, transcript.segments.count)
        for (decodedSegment, expected) in zip(decoded.segments, transcript.segments) {
            XCTAssertEqual(decodedSegment.id, expected.id)
            XCTAssertEqual(decodedSegment.startTime, expected.startTime)
            XCTAssertEqual(decodedSegment.endTime, expected.endTime)
            XCTAssertEqual(decodedSegment.text, expected.text)
        }
    }

    func testSRTExportFormat() throws {
        let content = try exportService.content(for: sampleTranscript, format: .srt)
        XCTAssertTrue(content.contains("1\n00:00:00,000 --> 00:00:01,500\nこんにちは"))
        XCTAssertTrue(content.contains("2\n00:00:01,500 --> 00:00:03,000\n世界"))

        // 隣接する境界セグメントもエラーなく出力できる
        let adjacentTranscript = Transcript(
            sourceFileName: "valid.wav",
            fullText: "a b",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 2, text: "a"),
                TranscriptSegment(startTime: 2, endTime: 4, text: "b"),
            ]
        )
        let adjacentSRT = try exportService.content(for: adjacentTranscript, format: .srt)
        XCTAssertTrue(adjacentSRT.contains("1\n00:00:00,000 --> 00:00:02,000\na"))
        XCTAssertTrue(adjacentSRT.contains("2\n00:00:02,000 --> 00:00:04,000\nb"))
    }

    func testVTTExportFormat() throws {
        let content = try exportService.content(for: sampleTranscript, format: .vtt)
        XCTAssertTrue(content.hasPrefix("WEBVTT"))
        XCTAssertTrue(content.contains("00:00:00.000 --> 00:00:01.500"))
        XCTAssertTrue(content.contains("こんにちは"))
    }

    func testSRTHandlesSpecialCharacters() throws {
        let transcript = Transcript(
            sourceFileName: "special.wav",
            fullText: "Line with <tags> & quotes \"test\"",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "Line with <tags> & quotes \"test\"")
            ]
        )
        let content = try exportService.content(for: transcript, format: .srt)
        XCTAssertTrue(content.contains("Line with <tags> & quotes \"test\""))
    }

    func testJSONExportIncludesSchemaVersion() throws {
        let content = try exportService.content(for: sampleTranscript, format: .json)
        let data = try XCTUnwrap(content.data(using: .utf8))
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        XCTAssertEqual(json["schemaVersion"] as? Int, Transcript.currentSchemaVersion)
    }

    func testJSONDecodeWithoutSchemaVersionUsesDefault() throws {
        let json = """
            {
              "id": "\(UUID().uuidString)",
              "sourceFileName": "test.wav",
              "language": "ja",
              "createdAt": "2026-01-01T00:00:00Z",
              "fullText": "hello",
              "segments": []
            }
            """
        let data = json.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Transcript.self, from: data)
        XCTAssertEqual(decoded.schemaVersion, Transcript.currentSchemaVersion)
    }

    func testMarkdownEscapesSpecialCharactersInFileName() throws {
        let transcript = Transcript(
            sourceFileName: "meeting [final] #1.wav",
            fullText: "hello",
            segments: []
        )
        let content = try exportService.content(for: transcript, format: .markdown)
        XCTAssertTrue(content.contains("meeting \\[final\\] \\#1.wav"))
    }

    func testMarkdownEscapesSpecialCharactersInSegmentText() throws {
        let transcript = Transcript(
            sourceFileName: "test.wav",
            fullText: "full text",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "text *italic* _under_ [link]")
            ]
        )
        let content = try exportService.content(for: transcript, format: .markdown)
        let segments = try XCTUnwrap(content.range(of: "## Segments")).upperBound
        XCTAssertTrue(
            content[segments...].contains("- [00:00:00.000 --> 00:00:01.000] text \\*italic\\* \\_under\\_ \\[link\\]"))
    }

    func testMarkdownKeepsMultilineSegmentInSingleListItem() throws {
        for newline in ["\n", "\r\n", "\r"] {
            let text = [
                "先頭", "- bullet", "+ bullet", "1. ordered", "> quote",
                "```swift", "code", "```", "~~~", "---", "", "末尾",
            ].joined(separator: newline)
            let transcript = Transcript(
                sourceFileName: "test.wav",
                fullText: "full text",
                segments: [
                    TranscriptSegment(startTime: 0, endTime: 1, text: text),
                    TranscriptSegment(startTime: 1, endTime: 2, text: "次のセグメント"),
                ]
            )

            let content = try exportService.content(for: transcript, format: .markdown)

            XCTAssertEqual(
                content,
                [
                    "# Transcript: test.wav", "", "## Full Text", "", "full text", "", "## Segments", "",
                    #"- [00:00:00.000 --> 00:00:01.000] 先頭 - bullet + bullet 1. ordered &gt; quote \`\`\`swift code \`\`\` \~\~\~ ---  末尾"#,
                    "- [00:00:01.000 --> 00:00:02.000] 次のセグメント",
                ].joined(separator: "\n"), "改行: \(newline.debugDescription)")
        }
    }

    func testMarkdownEscapesNewlinesTildeAndPipeInFileNameLanguageAndSegments() throws {
        for newline in ["\n", "\r\n", "\r"] {
            let transcript = Transcript(
                sourceFileName: "meeting~~draft~~|1\(newline)## Injected.wav",
                language: "ja~~v1~~|alt\(newline)- item",
                fullText: "body",
                segments: [
                    TranscriptSegment(startTime: 0, endTime: 1, text: "~~strike~~ | col")
                ]
            )

            let content = try exportService.content(for: transcript, format: .markdown)

            XCTAssertEqual(
                content,
                [
                    ##"# Transcript: meeting\~\~draft\~\~\|1 \#\# Injected.wav"##, "",
                    #"Language: ja\~\~v1\~\~\|alt - item"#, "",
                    "## Full Text", "", "body", "", "## Segments", "",
                    #"- [00:00:00.000 --> 00:00:01.000] \~\~strike\~\~ \| col"#,
                ].joined(separator: "\n"), "改行: \(newline.debugDescription)")
        }
    }

    func testMarkdownEscapesCodeAndHTMLWhilePreservingFullTextMarkdown() throws {
        let text = #"`code` ``nested ` code`` <b>text</b> <https://example.com> \` \<tag>"#
        let transcript = Transcript(
            sourceFileName: "test`<raw>.wav",
            language: "ja`<raw>",
            fullText: "`code`\n<b>full text</b>",
            segments: [TranscriptSegment(startTime: 0, endTime: 1, text: text)]
        )

        let content = try exportService.content(for: transcript, format: .markdown)

        XCTAssertEqual(
            content,
            [
                #"# Transcript: test\`&lt;raw&gt;.wav"#, "",
                #"Language: ja\`&lt;raw&gt;"#, "",
                "## Full Text", "", "`code`\n&lt;b&gt;full text&lt;/b&gt;", "", "## Segments", "",
                #"- [00:00:00.000 --> 00:00:01.000] \`code\` \`\`nested \` code\`\` &lt;b&gt;text&lt;/b&gt; &lt;https://example.com&gt; \\\` \\&lt;tag&gt;"#,
            ].joined(separator: "\n"))
    }

    func testNonMarkdownExportsPreserveMultilineTextAndSpecialCharacters() throws {
        let text = "先頭\r\n- item\n`code`\r<tag>"
        let transcript = Transcript(
            sourceFileName: "test.wav",
            fullText: text,
            segments: [TranscriptSegment(startTime: 0, endTime: 1, text: text)]
        )

        XCTAssertEqual(try exportService.content(for: transcript, format: .txt), text)
        XCTAssertEqual(
            try exportService.content(for: transcript, format: .srt),
            "1\n00:00:00,000 --> 00:00:01,000\n先頭\n- item\n`code`\n<tag>"
        )
        XCTAssertEqual(
            try exportService.content(for: transcript, format: .vtt),
            "WEBVTT\n\n00:00:00.000 --> 00:00:01.000\n先頭\n- item\n`code`\n&lt;tag&gt;"
        )
        let json = try exportService.content(for: transcript, format: .json)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Transcript.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.fullText, text)
        XCTAssertEqual(decoded.segments.first?.text, text)
    }

    func testMarkdownEscapesHTMLInAllVariableFields() throws {
        let cases = [
            (
                input: #"<script>alert("x" & 'y')</script>"#,
                escaped: "&lt;script&gt;alert(&quot;x&quot; &amp; &#39;y&#39;)&lt;/script&gt;"
            ),
            (
                input: #"<img src=x onerror="alert('x')">"#,
                escaped: "&lt;img src=x onerror=&quot;alert(&#39;x&#39;)&quot;&gt;"
            ),
        ]
        for testCase in cases {
            let transcript = Transcript(
                sourceFileName: testCase.input,
                language: testCase.input,
                fullText: testCase.input,
                segments: [TranscriptSegment(startTime: 0, endTime: 1, text: testCase.input)]
            )
            let content = try exportService.content(for: transcript, format: .markdown)
            let expected = """
                # Transcript: \(testCase.escaped)

                Language: \(testCase.escaped)

                ## Full Text

                \(testCase.escaped)

                ## Segments

                - [00:00:00.000 --> 00:00:01.000] \(testCase.escaped)
                """
            XCTAssertEqual(content, expected, testCase.input)
        }
    }

    func testMarkdownPreservesFullTextFormattingAndLiteralEntities() throws {
        let transcript = Transcript(
            sourceFileName: "test.wav",
            fullText: "# 見出し\n\n*強調* _下線_ [link](https://example.invalid) `code`\n&lt;tag&gt; &amp; &#39;",
            segments: []
        )
        let content = try exportService.content(for: transcript, format: .markdown)
        let expected = """
            # Transcript: test.wav

            ## Full Text

            # 見出し

            *強調* _下線_ [link](https://example.invalid) `code`
            &amp;lt;tag&amp;gt; &amp;amp; &amp;#39;

            ## Segments

            """
        XCTAssertEqual(content, expected)
    }

    func testMarkdownPreservesLiteralHTMLCharactersInsideCode() throws {
        let codeSamples = [
            #"日本語 `if a < b && s == "x" { print('y') }`"#,
            #"``nested ` <tag> & "quoted"``"#,
            "`first\n<tag> & \"quoted\"`",
            "```swift\nprint(\"hello\")\nif a < b && c > d {}\n```",
            "~~~\n<tag> & \"quoted\"\n~~~",
            "    print(\"hello\")\n    <tag> & 'quoted'\n",
            "\tprint(\"hello\")\n\t<tag> & 'quoted'\n",
            "> ```swift\n> if a < b && s == \"x\" {}\n> ```",
            "- item\n\n  ```swift\n  print(\"hello\")\n  ```",
        ]
        for newline in ["\n", "\r\n", "\r"] {
            for sample in codeSamples {
                let code = sample.replacingOccurrences(of: "\n", with: newline)
                let fullText = code + newline + newline + "<b>raw</b>"
                let transcript = Transcript(sourceFileName: "test.wav", fullText: fullText)
                let content = try exportService.content(for: transcript, format: .markdown)
                let expected = code + newline + newline + "&lt;b&gt;raw&lt;/b&gt;"
                XCTAssertTrue(
                    content.contains("## Full Text\n\n" + expected + "\n\n## Segments"), fullText.debugDescription)
            }
        }
    }

    func testMarkdownDoesNotTreatBackticksInsideRawHTMLAsCode() throws {
        let cases: [(input: String, expectedFullText: String)] = [
            (
                #"<img title="`code`" src=x onerror="alert('x')">"#,
                #"&lt;img title=&quot;`code`&quot; src=x onerror=&quot;alert(&#39;x&#39;)&quot;&gt;"#
            ),
            (
                "<script>\n`if a < b && s == \"x\"`\n</script>",
                "&lt;script&gt;\n`if a &lt; b &amp;&amp; s == &quot;x&quot;`\n&lt;/script&gt;"
            ),
        ]
        for testCase in cases {
            let transcript = Transcript(sourceFileName: "test.wav", fullText: testCase.input)
            let content = try exportService.content(for: transcript, format: .markdown)
            let expected = """
                # Transcript: test.wav

                ## Full Text

                \(testCase.expectedFullText)

                ## Segments

                """
            XCTAssertEqual(content, expected)
        }
    }

    func testHTMLEscapingIsLimitedToMarkdownExport() throws {
        let text = #"日本語 <script>alert("x" & 'y')</script>"#
        let transcript = Transcript(
            sourceFileName: text,
            language: text,
            fullText: text,
            segments: [TranscriptSegment(startTime: 0, endTime: 1, text: text)]
        )
        XCTAssertEqual(try exportService.content(for: transcript, format: .txt), text)
        XCTAssertTrue(try exportService.content(for: transcript, format: .srt).hasSuffix(text))
        // VTT は WebVTT のタグ・実体記号 (&, <, >) のみエスケープし、引用符は Markdown HTML のように変換しない。
        XCTAssertTrue(
            try exportService.content(for: transcript, format: .vtt)
                .hasSuffix(#"日本語 &lt;script&gt;alert("x" &amp; 'y')&lt;/script&gt;"#)
        )
        let json = try exportService.content(for: transcript, format: .json)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Transcript.self, from: XCTUnwrap(json.data(using: .utf8)))
        XCTAssertEqual(decoded.sourceFileName, text)
        XCTAssertEqual(decoded.language, text)
        XCTAssertEqual(decoded.fullText, text)
        XCTAssertEqual(decoded.segments.first?.text, text)
    }

    func testSRTAndVTTStripControlCharactersAndSanitizeFallbackSegment() throws {
        let crafted =
            "hello\u{0000}\u{0007}\u{001B}\u{007F}\n\n00:01:00.000 --> 00:02:00.000\n<v Speaker><00:00:01.000>spoof"
        let transcript = Transcript(
            sourceFileName: "fallback.wav",
            fullText: crafted,
            segments: []
        )

        let srt = try exportService.content(for: transcript, format: .srt)
        XCTAssertEqual(srt.components(separatedBy: "\n\n").count, 1)
        XCTAssertFalse(srt.contains("\u{0000}"))
        XCTAssertFalse(srt.contains("\u{0007}"))
        XCTAssertFalse(srt.contains("\u{001B}"))
        XCTAssertFalse(srt.contains("\u{007F}"))
        XCTAssertTrue(srt.contains("00:01:00.000 -- > 00:02:00.000"))

        let vtt = try exportService.content(for: transcript, format: .vtt)
        XCTAssertEqual(vtt.components(separatedBy: "\n\n").count, 2)
        XCTAssertFalse(vtt.contains("\u{0000}"))
        XCTAssertTrue(vtt.contains("00:01:00.000 --&gt; 00:02:00.000"))
        XCTAssertTrue(vtt.contains("&lt;v Speaker&gt;&lt;00:00:01.000&gt;spoof"))
    }

    func testTimestampsAreZeroPaddedAcrossBoundaries() throws {
        let cases: [(TimeInterval, String, String)] = [
            (0, "00:00:00.000", "00:16:40.000"),
            (0.001, "00:00:00.001", "00:16:40.001"),
            (0.01, "00:00:00.010", "00:16:40.010"),
            (0.1, "00:00:00.100", "00:16:40.100"),
            (0.999, "00:00:00.999", "00:16:40.999"),
            (1.0, "00:00:01.000", "00:16:41.000"),
            (59.999, "00:00:59.999", "00:17:39.999"),
            (60.0, "00:01:00.000", "00:17:40.000"),
            (3599.999, "00:59:59.999", "01:16:39.999"),
            (3600.0, "01:00:00.000", "01:16:40.000"),
            (359_999.999, "99:59:59.999", "100:16:39.999"),
            (360_000.0, "100:00:00.000", "100:16:40.000"),
        ]

        for (startTime, expectedStart, expectedEnd) in cases {
            let transcript = Transcript(
                sourceFileName: "time.wav",
                fullText: "text",
                segments: [TranscriptSegment(startTime: startTime, endTime: startTime + 1000, text: "text")]
            )
            let expectedSRTStart = expectedStart.replacingOccurrences(of: ".", with: ",")
            let expectedSRTEnd = expectedEnd.replacingOccurrences(of: ".", with: ",")
            let srt = try exportService.content(for: transcript, format: .srt)
            XCTAssertEqual(srt, "1\n\(expectedSRTStart) --> \(expectedSRTEnd)\ntext", "SRT \(startTime)")
            let vtt = try exportService.content(for: transcript, format: .vtt)
            XCTAssertEqual(vtt, "WEBVTT\n\n\(expectedStart) --> \(expectedEnd)\ntext", "VTT \(startTime)")
            let markdown = try exportService.content(for: transcript, format: .markdown)
            XCTAssertEqual(
                markdown,
                [
                    "# Transcript: time.wav", "", "## Full Text", "", "text", "", "## Segments", "",
                    "- [\(expectedStart) --> \(expectedEnd)] text",
                ].joined(separator: "\n"), "Markdown \(startTime)")
        }
    }

    func testSubtitleSanitizeDetailedPathsExactly() throws {
        func srt(_ text: String) throws -> String {
            let transcript = Transcript(
                sourceFileName: "sanitize.wav",
                fullText: text,
                segments: [TranscriptSegment(startTime: 0, endTime: 1, text: text)]
            )
            return try exportService.content(for: transcript, format: .srt)
        }

        let header = "1\n00:00:00,000 --> 00:00:01,000\n"
        XCTAssertEqual(try srt("a --> b"), header + "a -- > b")
        XCTAssertEqual(try srt("a\r\nb"), header + "a\nb")
        XCTAssertEqual(try srt("a\n\nb"), header + "a\nb")
        XCTAssertEqual(try srt("a\tb"), header + "a\tb")
        // 空白だけの本文は空キューとして出さない。
        XCTAssertEqual(try srt("\t"), "")

        let vttTranscript = Transcript(
            sourceFileName: "sanitize.wav",
            fullText: "a & b <c> --> d",
            segments: [TranscriptSegment(startTime: 0, endTime: 1, text: "a & b <c> --> d")]
        )
        XCTAssertEqual(
            try exportService.content(for: vttTranscript, format: .vtt),
            "WEBVTT\n\n00:00:00.000 --> 00:00:01.000\na &amp; b &lt;c&gt; --&gt; d"
        )
    }

    func testMarkdownSingleLineCombinesCRLFHTMLAndMarkdownEscapesExactly() throws {
        let transcript = Transcript(
            sourceFileName: "a\r\nb & <c>",
            fullText: "body",
            segments: [TranscriptSegment(startTime: 0, endTime: 1, text: "a\r\nb & <c> # |")]
        )

        XCTAssertEqual(
            try exportService.content(for: transcript, format: .markdown),
            [
                "# Transcript: a b &amp; &lt;c&gt;", "", "## Full Text", "", "body", "", "## Segments", "",
                "- [00:00:00.000 --> 00:00:01.000] a b &amp; &lt;c&gt; \\# \\|",
            ].joined(separator: "\n")
        )
    }

    func testMarkdownEscapesBackslashAndStarTogetherExactly() throws {
        let transcript = Transcript(
            sourceFileName: "test.wav",
            fullText: "body",
            segments: [TranscriptSegment(startTime: 0, endTime: 1, text: #"\*"#)]
        )

        XCTAssertTrue(
            try exportService.content(for: transcript, format: .markdown)
                .contains(#"- [00:00:00.000 --> 00:00:01.000] \\\*"#)
        )
    }

    func testEmptySegmentsUseFallbackExactlyInSRTAndVTT() throws {
        let transcript = Transcript(sourceFileName: "empty.wav", fullText: "hello", segments: [])

        XCTAssertEqual(
            try exportService.content(for: transcript, format: .srt),
            "1\n00:00:00,000 --> 00:00:01,000\nhello"
        )
        XCTAssertEqual(
            try exportService.content(for: transcript, format: .vtt),
            "WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nhello"
        )
    }
}
