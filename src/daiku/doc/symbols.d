/// Reads the declarations of a module from the JSON description which is written by the compiler.
module daiku.doc.symbols;

import core.demangle : demangleType;
import std.algorithm : among, canFind, countUntil, filter, startsWith;
import std.array : array, join, split;
import std.json : JSONValue;
import std.regex : ctRegex, matchAll, matchFirst, replaceAll;
import std.string : indexOf, lastIndexOf, strip;

import daiku.doc.hardware;

/// A module with its declarations.
struct Module
{
    /// The complete name, for example `daiku.core.types`
    string name;

    /// The first sentence of the comment
    string summary;

    /// The complete comment without markup
    string text;

    /// Declarations in the order of the source file. Members follow their parent.
    Symbol[] symbols;

    /// The components and ports with their signals
    Hardware[] hardware;

    /// For every anchor, the complete names of all types in the signature: `Value` is `daiku.ir.node.Value`.
    string[string][string] types;

    /// For every anchor, the names of all parameters, also the ones of templates
    string[][string] parameters;

    /// Returns: The name of the generated page.
    string page() const => name ~ ".html";
}

/// A declaration.
struct Symbol
{
    ///
    string name;

    /// The anchor on the page, which contains the names of the parents: `Counter.port`
    string anchor;

    /// For example `function`. It is also the name of the class in the style sheet.
    string kind;

    /// The first sentence of the comment
    string summary;

    /// The complete comment without markup
    string text;

    /// Either `private` or `package`, or null for declarations which are visible in other packages.
    string visibility;

    /// Whether the declaration or one of its parents is not visible in other packages.
    bool isInternal;

    /// Returns: The names of the parents, or null for a declaration in the module.
    string parent() const
    {
        return anchor.length > name.length ? anchor[0 .. $ - name.length - 1] : null;
    }
}

/**
 * Read a module.
 *
 * The result contains all declarations, also the ones without a comment.
 */
Module parseModule(JSONValue json)
{
    Module result;
    result.name = json["name"].str;
    result.text = plainText(comment(json));
    result.summary = firstSentence(result.text);
    addMembers(result, json, null, false);
    return result;
}

/**
 * Add the signals of components and ports.
 *
 * The signals replace the declarations which were found by Ddoc, because it does not find all of them.
 */
void addHardware(ref Module[] modules, HardwareModule[] hardware)
{
    foreach (ref each; modules)
    {
        foreach (found; hardware.filter!(other => other.name == each.name))
        {
            foreach (declaration; found.declarations)
            {
                addHardware(each, declaration);
            }
        }
    }
}

private void addHardware(ref Module module_, Hardware declaration)
{
    const position = module_.symbols.countUntil!(symbol => symbol.anchor == declaration.anchor);
    if (position < 0)
        return;
    module_.hardware ~= declaration;
    module_.symbols[position].kind = declaration.kind;

    Symbol[] signals;
    foreach (signal; declaration.signals)
    {
        const text = plainText(signal.comment);
        signals ~= Symbol(signal.name, declaration.anchor ~ "." ~ signal.name, signal.kind,
            text.length ? firstSentence(text) : signal.kind ~ " " ~ signal.type, text, null,
            signal.isInternal || module_.symbols[position].isInternal);
    }
    auto others = module_.symbols[position + 1 .. $]
        .filter!(symbol => !isReplaced(symbol.anchor, declaration)).array;
    module_.symbols = module_.symbols[0 .. position + 1] ~ signals ~ others;
}

/// Returns: Whether an entry of Ddoc describes something which is in the list of signals.
bool isReplaced(string anchor, const Hardware declaration)
{
    if (!anchor.startsWith(declaration.anchor ~ "."))
        return false;
    const name = anchor[declaration.anchor.length + 1 .. $];

    // The compiler generates the struct `Port` and the field `port`.
    return declaration.signals.canFind!(signal => signal.name == name)
        || (declaration.kind == "component"
            && (name == "port" || name == "Port" || name.startsWith("Port.")));
}

private void addMembers(ref Module result, JSONValue json, string parent, bool isInternal)
{
    auto members = "members" in json;
    if (!members)
        return;
    foreach (member; members.array)
    {
        const kind = findKind(member, parent);
        auto name = "name" in member;
        if (kind is null || !name || name.str.startsWith("__unittest"))
            continue;
        const anchor = parent.length ? parent ~ "." ~ name.str : name.str;
        const text = plainText(comment(member));
        auto protection = "protection" in member;
        const visibility = protection && protection.str.among("private", "package") ? protection.str : null;
        const isMemberInternal = isInternal || visibility;
        addTypes(result, anchor, templateContent(member));
        foreach (declaration; [member, templateContent(member)])
        {
            auto parameters = "parameters" in declaration;
            foreach (parameter; parameters ? parameters.array : null)
            {
                if (auto parameterName = "name" in parameter)
                    result.parameters[anchor] ~= parameterName.str;
            }
        }

        // Overloads have the same anchor. If one of them is visible, it is the one which is described.
        const symbol = Symbol(name.str, anchor, kind, firstSentence(text), text, visibility, isMemberInternal);
        const position = result.symbols.countUntil!(each => each.anchor == anchor);
        if (position < 0)
            result.symbols ~= symbol;
        else if (result.symbols[position].isInternal && !isMemberInternal)
            result.symbols[position] = symbol;
        addMembers(result, templateContent(member), anchor, isMemberInternal);
    }
}

/// Store the complete names of all types in a declaration. They are not known for the members of templates.
private void addTypes(ref Module result, string anchor, JSONValue json)
{
    void add(JSONValue declaration)
    {
        foreach (key; ["deco", "base"])
        {
            auto value = key in declaration;
            if (!value)
                continue;
            const type = key == "deco" ? demangleType(value.str).idup : value.str;
            foreach (match; type.matchAll(ctRegex!`[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)+`))
            {
                const name = match.hit;
                result.types.require(anchor)[name[name.lastIndexOf('.') + 1 .. $]] = name;
            }
        }
    }

    add(json);
    auto parameters = "parameters" in json;
    foreach (parameter; parameters ? parameters.array : null)
    {
        add(parameter);
    }
}

/// Returns: The class or function in a template with the same name, or the declaration itself.
private JSONValue templateContent(JSONValue json)
{
    if (json["kind"].str != "template")
        return json;
    auto members = "members" in json;
    foreach (member; members ? members.array : null)
    {
        auto name = "name" in member;
        if (name && name.str == json["name"].str)
            return member;
    }
    return json;
}

/// Returns: The kind for the reader of the documentation, or null for other declarations.
private string findKind(JSONValue json, string parent)
{
    const kind = templateContent(json)["kind"].str;
    switch (kind)
    {
        case "class", "struct", "union", "interface", "enum", "function", "template", "alias":
            return kind;
        case "enum member":
            return "value";
        case "constructor":
            return "constructor";
        case "variable":
            auto storage = "storageClass" in templateContent(json);
            if (storage && storage.array.canFind(JSONValue("enum")))
                return "constant";
            return parent.length ? "field" : "variable";
        default:
            return null;
    }
}

private string comment(JSONValue json)
{
    auto result = "comment" in json;
    return result ? result.str : null;
}

/// Remove the markup of Ddoc from a comment.
string plainText(string comment)
{

    // Code of examples
    comment = comment.replaceAll(ctRegex!(`^ *-{3,}.*?^ *-{3,} *$`, "ms"), "");
    // Scripts are not a part of the text.
    comment = comment.replaceAll(ctRegex!`\$\(SCRIPT [^()]*\)`, "");
    // Only keep the text of a link.
    comment = comment.replaceAll(ctRegex!(`\$\((?:LINK2|LINK_TITLE|SYMBOL_LINK) [^,()]*, *`), "$$(D ");
    // Macros such as `$(D text)`, starting with the innermost ones
    enum macro_ = ctRegex!(`\$\([A-Z_0-9]+ ?([^()]*)\)`);
    while (comment.matchFirst(macro_))
    {
        comment = comment.replaceAll(macro_, "$1");
    }
    comment = comment.replaceAll(ctRegex!("[`*]"), "");
    // An empty line starts a new paragraph.
    return comment.strip.replaceAll(ctRegex!(`[ \t]*\n[ \t]*\n\s*`), "\n\n")
        .replaceAll(ctRegex!(`([^\n])\n([^\n])`), "$1 $2")
        .replaceAll(ctRegex!(`  +`), " ");
}

private string firstSentence(string text)
{
    const paragraph = text.split("\n\n").length ? text.split("\n\n")[0] : null;
    const end = paragraph.indexOf(". ");
    return end < 0 ? paragraph : paragraph[0 .. end + 1];
}

unittest
{
    assert(plainText("A `Bool` in\n$(D code $(B x)).\n\nSecond.\n---\nint a;\n---\n")
        == "A Bool in code x.\n\nSecond.");
    assert(plainText("$(SCRIPT a = 1;)\nText") == "Text");
    assert(plainText("See $(LINK2 https://dlang.org, D).") == "See D.");
    assert(firstSentence("One, e.g. two. Three") == "One, e.g.");
    assert(firstSentence("Only one\n\nMore. Text") == "Only one");
}

unittest
{
    import std.algorithm : equal, map;
    import std.json : parseJSON;

    auto result = parseModule(parseJSON(`{
        "name": "a.b", "kind": "module", "comment": "Text. More.",
        "members": [
            {"name": "Fifo", "kind": "template", "comment": "Buffer", "members": [
                {"name": "Fifo", "kind": "class", "members": [
                    {"name": "depth", "kind": "variable", "storageClass": ["enum"], "comment": "Size"},
                    {"name": "hidden", "kind": "variable", "protection": "private", "comment": "x"},
                    {"name": "plain", "kind": "variable"}
                ]}
            ]},
            {"name": "f", "kind": "function", "comment": "First", "deco": "FC1a1b1CZi", "parameters": [
                {"name": "p", "deco": "C1a1b1C"}
            ]},
            {"name": "f", "kind": "function", "comment": "Second"},
            {"name": "g", "kind": "function", "protection": "package", "comment": "x"}
        ]
    }`));
    assert(result.summary == "Text.");
    assert(result.symbols.map!(each => each.kind ~ " " ~ each.anchor)
        .equal(["class Fifo", "constant Fifo.depth", "field Fifo.hidden", "field Fifo.plain", "function f",
            "function g"]));
    assert(result.symbols[1].parent == "Fifo" && result.symbols[0].parent is null);
    assert(result.symbols[2].visibility == "private" && result.symbols[5].visibility == "package");
    assert(result.symbols[2].isInternal && !result.symbols[3].isInternal);
    assert(result.types["f"] == ["C": "a.b.C"]);
    assert(result.parameters["f"].canFind("p"));
}
