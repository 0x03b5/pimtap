import Foundation
import Testing
@testable import PimTapKit

@Test func markdownParsesCJKHeadingsBoldListsAndFencedBlocks() {
    let sample = """
    # 多模态 Agent 是什么

    一句话概括：**能同时"看懂、听懂、读通"多种类型的信息，并且能自主规划步骤、调用工具、动手完成任务的 AI 系统。**

    ## 一、多模态 (Multimodal)

    - **图像**：照片、截图、图表、扫描件
    - **视频**：监控、录像、直播流

    关键在于把这些不同形式的数据**对齐到同一套理解空间**里。

    ```
    感知环境 → 规划/分解任务 → 调用工具执行 → 观察结果 → 调整 → 循环……
    ```

    它具备四个要素：**感知、记忆、规划、行动（工具调用）**。
    """

    let blocks = MarkdownParser.parse(sample)
    #expect(blocks.count == 7)
    #expect(blocks[0] == .heading(level: 1, content: [.text("多模态 Agent 是什么")]))
    #expect(blocks[1] == .paragraph([
        .text("一句话概括："),
        .bold([.text("能同时\"看懂、听懂、读通\"多种类型的信息，并且能自主规划步骤、调用工具、动手完成任务的 AI 系统。")])
    ]))
    #expect(blocks[2] == .heading(level: 2, content: [.text("一、多模态 (Multimodal)")]))
    #expect(blocks[3] == .list([
        MarkdownListItem(kind: .bullet, indent: 0, content: [.bold([.text("图像")]), .text("：照片、截图、图表、扫描件")]),
        MarkdownListItem(kind: .bullet, indent: 0, content: [.bold([.text("视频")]), .text("：监控、录像、直播流")])
    ]))
    #expect(blocks[4] == .paragraph([
        .text("关键在于把这些不同形式的数据"),
        .bold([.text("对齐到同一套理解空间")]),
        .text("里。")
    ]))
    #expect(blocks[5] == .codeBlock(language: nil, code: "感知环境 → 规划/分解任务 → 调用工具执行 → 观察结果 → 调整 → 循环……"))
    #expect(blocks[6] == .paragraph([
        .text("它具备四个要素："),
        .bold([.text("感知、记忆、规划、行动（工具调用）")]),
        .text("。")
    ]))
}

@Test func markdownHandlesInlineFormattingAndProtectsIdentifiers() {
    let inlines = MarkdownParser.parseInlines(
        "Use `snake_case` and snake_case_name with **bold *italic***, ~~old~~, 2 * 3 * 4, and \\*literal\\*."
    )
    #expect(inlines == [
        .text("Use "),
        .code("snake_case"),
        .text(" and snake_case_name with "),
        .bold([.text("bold "), .italic([.text("italic")])]),
        .text(", "),
        .strikethrough([.text("old")]),
        .text(", 2 * 3 * 4, and *literal*.")
    ])

    let codeWithStars = MarkdownParser.parseInlines("**keep `a**b` intact**")
    #expect(codeWithStars == [.bold([.text("keep "), .code("a**b"), .text(" intact")])])

    let doubleTicks = MarkdownParser.parseInlines("`` `backtick` ``")
    #expect(doubleTicks == [.code("`backtick`")])

    let underscoreBoundary = MarkdownParser.parseInlines("foo__bar__baz and _emphasis_ and __strong__")
    #expect(underscoreBoundary == [
        .text("foo__bar__baz and "),
        .italic([.text("emphasis")]),
        .text(" and "),
        .bold([.text("strong")])
    ])
}

@Test func markdownLinksEnforceSafeSchemesAndHandleBareURLs() throws {
    let url = try #require(URL(string: "https://example.com/docs_(v1)"))
    let wiki = try #require(URL(string: "https://example.org/wiki/Swift_(programming_language)"))
    let mail = try #require(URL(string: "mailto:help@example.com"))

    #expect(MarkdownParser.parseInlines("[Docs](https://example.com/docs_(v1) \"Title\")") == [
        .link([.text("Docs")], url)
    ])
    #expect(MarkdownParser.parseInlines("[Unsafe](javascript:alert(1)) [Local](file:///etc/hosts)") == [
        .text("Unsafe Local")
    ])
    #expect(MarkdownParser.parseInlines("![Architecture diagram](https://example.com/pic.png)") == [
        .text("Architecture diagram")
    ])
    #expect(MarkdownParser.parseInlines("<mailto:help@example.com>") == [
        .link([.text("mailto:help@example.com")], mail)
    ])
    #expect(MarkdownParser.parseInlines("见 https://example.org/wiki/Swift_(programming_language)。") == [
        .text("见 "),
        .link([.text("https://example.org/wiki/Swift_(programming_language)")], wiki),
        .text("。")
    ])
}

@Test func markdownParsesTablesListsBlockquotesAndStreamingPartialInput() {
    let doc = """
    | 维度 | 多模态大模型 | 多模态 Agent |
    | :--- | :---: | ---: |
    | **核心** | 生成回复 | `感知 | 执行` |
    | 转义 | a \\| b | 闭环 |

    > 第一行引用
    > - 引用中的条目

    ---

    1. 第一步
       续行说明
      - [x] 已完成
      - [ ] 待处理

    ```swift
    let answer = 42
    """

    let blocks = MarkdownParser.parse(doc)
    #expect(blocks.count == 5)
    #expect(blocks[0] == .table(MarkdownTable(
        alignments: [.leading, .center, .trailing],
        headers: [[.text("维度")], [.text("多模态大模型")], [.text("多模态 Agent")]],
        rows: [
            [[.bold([.text("核心")])], [.text("生成回复")], [.code("感知 | 执行")]],
            [[.text("转义")], [.text("a | b")], [.text("闭环")]]
        ]
    )))
    #expect(blocks[1] == .blockquote([
        .paragraph([.text("第一行引用")]),
        .list([MarkdownListItem(kind: .bullet, indent: 0, content: [.text("引用中的条目")])])
    ]))
    #expect(blocks[2] == .thematicBreak)
    #expect(blocks[3] == .list([
        MarkdownListItem(kind: .ordered("1"), indent: 0, content: [.text("第一步\n续行说明")]),
        MarkdownListItem(kind: .task(true), indent: 1, content: [.text("已完成")]),
        MarkdownListItem(kind: .task(false), indent: 1, content: [.text("待处理")])
    ]))
    // Unclosed code fence while streaming renders cleanly as a code block.
    #expect(blocks[4] == .codeBlock(language: "swift", code: "let answer = 42"))

    // Unclosed inline syntax mid-stream stays literal without throwing or dropping text.
    #expect(MarkdownParser.parseInlines("正在输出 **尚未闭合和 `代码") == [.text("正在输出 **尚未闭合和 `代码")])
}

@Test func markdownDoesNotMisparseInlineBackticksOrHorizontalRuleAsTable() {
    let text = """
    Inline ```code``` stays in paragraph.

    A sentence
    ---
    Next paragraph
    """
    let blocks = MarkdownParser.parse(text)
    #expect(blocks == [
        .paragraph([.text("Inline "), .code("code"), .text(" stays in paragraph.")]),
        .paragraph([.text("A sentence")]),
        .thematicBreak,
        .paragraph([.text("Next paragraph")])
    ])
}
