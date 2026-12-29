/**
 * Highlights D code in the generated pages.
 *
 * Ddoc only detects keywords, strings and comments. This module assigns the same classes as the extension code-d
 * for Visual Studio Code, which derives the meaning of a name from the text next to it. The colors are in the
 * style sheet.
 */
module daiku.doc.highlight;

import std.algorithm : among, canFind, startsWith;
import std.array : appender, replace, split;
import std.conv : text;
import std.regex : ctRegex, matchAll, matchFirst, replaceAll;
import std.string : indexOf;

private enum token = ctRegex!(`(?P<tag><[^>]*>)`
    ~ `|(?P<comment>//[^\n]*|/\*.*?\*/|/\+.*?\+/)`
    ~ `|(?P<string>"(?:\\.|[^"\\])*"|&quot;(?:\\.|[^\\])*?&quot;|` ~ "`[^`]*`" ~ `|'(?:\\.|[^'\\])+')`
    ~ `|(?P<entity>&#?\w+;)`
    ~ `|(?P<attribute>@\w+)`
    ~ `|(?P<number>\b\d(?:\w|\.\d)*)`
    ~ `|(?P<bracket>[()\[\]{}])`
    ~ `|(?P<name>\b[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*)`, "s");

/**
 * Add elements with the classes `comment`, `string`, `escape`, `attribute`, `number`, `keyword`, `control`,
 * `type`, `function`, `variable`, and `bracket1` to `bracket3` for nested brackets.
 *
 * Params:
 *     code = HTML text. Special characters are escaped. Existing elements are not modified.
 *     findType = returns the link to a type, or null
 */
string highlight(string code, scope string delegate(string) findType = null)
{
    auto result = appender!string();
    string previous;
    string previousTag;
    size_t position;
    size_t depth;

    void add(string name, string content)
    {
        result ~= name ? "<span class=\"" ~ name ~ "\">" ~ content ~ "</span>" : content;
    }

    foreach (match; code.matchAll(token))
    {
        const start = match.pre.length;
        result ~= code[position .. start];
        position = start + match.hit.length;

        if (match["tag"] || match["entity"])
        {
            result ~= match.hit;
            previousTag = match.hit;
            continue;
        }

        // The name in the signature of a declaration does not need a link.
        const isDeclared = previousTag == "<strong>";
        previousTag = null;

        if (match["bracket"])
        {
            const isClosing = ")]}".canFind(match.hit);
            if (isClosing && depth > 0)
                depth--;
            add(text("bracket", depth % 3 + 1), match.hit);
            if (!isClosing)
                depth++;

            // The name of a declaration directly follows the keyword.
            previous = null;
        }
        else if (match["string"])
        {
            add("string", match.hit[0] == '`' ? match.hit
                : match.hit.replaceAll(ctRegex!`\\.`, `<span class="escape">$&</span>`));
        }
        else if (match["name"])
        {
            // Keywords are not a part of a name with dots, such as `this.name`.
            string name = match.hit;
            const dot = name.indexOf('.');
            if (dot > 0 && isKeyword(name[0 .. dot]))
            {
                add(name.startsWith("this.") ? "function" : "keyword", name[0 .. dot]);
                result ~= ".";
                name = name[dot + 1 .. $];
                previous = null;
            }
            add(classOf(name, previous, match.post), isDeclared ? name : addLinks(name, findType));
            previous = name;
        }
        else
        {
            add(match["comment"] ? "comment" : match["attribute"] ? "attribute" : "number", match.hit);
        }
    }
    result ~= code[position .. $];
    return result[];
}

/// Add links to the types in a name, for example to `Scalar` in `Scalar.boolean`.
private string addLinks(string name, scope string delegate(string) findType)
{
    import std.algorithm : map;
    import std.array : join;
    import std.ascii : isUpper;

    if (!findType)
        return name;
    return name.split(".").map!((part) {
        const link = isUpper(part[0]) ? findType(part) : null;
        return link ? "<a href=\"" ~ link ~ "\">" ~ part ~ "</a>" : part;
    }).join(".");
}

private string classOf(string word, string previous, string next)
{
    if (word.among("if", "else", "while", "do", "for", "foreach", "foreach_reverse", "switch", "case",
        "default", "continue", "break", "return", "goto", "with", "try", "catch", "finally", "throw")
        || (word == "static" && next.matchFirst(ctRegex!`^\s+(?:if|foreach|foreach_reverse)\b`))
        || (word == "final" && next.matchFirst(ctRegex!`^\s+switch\b`))
        || (word == "scope" && next.matchFirst(ctRegex!`^\s*\((?:exit|success|failure)\)`)))
        return "control";

    const isCall = !next.matchFirst(ctRegex!`^(?:</strong>)?\s*\(`).empty;
    if (word == "this" && isCall)
        return "function";
    if (word == "is" && !isCall)
        return null;
    if (isKeyword(word))
        return "keyword";
    if (previous.among("class", "struct", "union", "interface", "enum", "template"))
        return "type";
    return isCall ? "function" : "variable";
}

private bool isKeyword(string word)
{
    return word.among("abstract", "alias", "align", "asm", "assert", "auto", "bool", "byte", "cast", "char",
        "class", "const", "dchar", "debug", "delegate", "deprecated", "double", "enum", "export", "extern",
        "false", "final", "float", "function", "immutable", "import", "in", "inout", "int", "interface",
        "invariant", "is", "lazy", "long", "mixin", "module", "new", "noreturn", "nothrow", "null", "out",
        "override", "package", "pragma", "private", "protected", "ptrdiff_t", "public", "pure", "real", "ref",
        "scope", "shared", "short", "size_t", "static", "string", "struct", "super", "synchronized",
        "template", "this", "true", "typeid", "typeof", "ubyte", "uint", "ulong", "union", "unittest",
        "ushort", "version", "void", "wchar", "__FILE__", "__FUNCTION__", "__LINE__", "__MODULE__",
        "__gshared", "__traits") != 0;
}

unittest
{
    static string span(string name, string text) => "<span class=\"" ~ name ~ "\">" ~ text ~ "</span>";

    static string find(string name) => name == "Scalar" ? "#Scalar" : null;

    assert(highlight("@input UInt!8 a;")
        == span("attribute", "@input") ~ " " ~ span("variable", "UInt") ~ "!" ~ span("number", "8") ~ " "
        ~ span("variable", "a") ~ ";");
    assert(highlight("if (a.f(x[0x1F]))")
        == span("control", "if") ~ " " ~ span("bracket1", "(") ~ span("function", "a.f")
        ~ span("bracket2", "(") ~ span("variable", "x") ~ span("bracket3", "[") ~ span("number", "0x1F")
        ~ span("bracket3", "]") ~ span("bracket2", ")") ~ span("bracket1", ")"));
    assert(highlight("this.a = Scalar.boolean", (name) => find(name))
        == span("function", "this") ~ "." ~ span("variable", "a") ~ " = "
        ~ span("variable", `<a href="#Scalar">Scalar</a>.boolean`));

    assert(highlight("struct { Clk") == span("keyword", "struct") ~ " " ~ span("bracket1", "{") ~ " "
        ~ span("variable", "Clk"));

    // Names in strings and comments are not highlighted, and escaped characters remain.
    assert(highlight(`"if \" a" // return`)
        == span("string", `"if ` ~ span("escape", `\"`) ~ ` a"`) ~ " " ~ span("comment", "// return"));
    assert(highlight("1 &lt; 2") == span("number", "1") ~ " &lt; " ~ span("number", "2"));

    // The name in the signature of a declaration
    assert(highlight("struct <strong>Scalar</strong>;", (name) => find(name))
        == span("keyword", "struct") ~ " <strong>" ~ span("type", "Scalar") ~ "</strong>;");
    assert(highlight("<strong>min</strong>()") == "<strong>" ~ span("function", "min") ~ "</strong>"
        ~ span("bracket1", "(") ~ span("bracket1", ")"));
}
