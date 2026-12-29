/// Completes the pages which are written by the compiler.
module daiku.doc.pages;

import std.algorithm : any, canFind, endsWith, filter, find, findSplitBefore, map, sort, startsWith;
import std.array : appender, array, empty, join, replace, replaceFirst;
import std.base64 : Base64;
import std.conv : to;
import std.file : readText, write;
import std.path : buildPath;
import std.regex : Captures, ctRegex, matchAll, matchFirst, replaceAll;
import std.string : indexOf, lastIndexOf;
import std.uni : icmp;

import daiku.doc.entries;
import daiku.doc.hardware;
import daiku.doc.highlight;
import daiku.doc.links;
import daiku.doc.project;
import daiku.doc.signatures;
import daiku.doc.symbols;

/**
 * Complete all pages, and add the start page, the style sheets and the script.
 *
 * Params:
 *     project = the package
 *     modules = all modules. The compiler has written the page of each module to `output`.
 *     output = directory of the pages
 */
void writePages(Project project, const Module[] modules, string output)
{
    const index = new Index(modules);
    foreach (each; modules)
    {
        const path = buildPath(output, each.page);
        const content = completeContent(readText(path), each, index);
        write(path, createPage(project, each.name, navigation(modules, each.name), content));
    }
    write(buildPath(output, "index.html"), createPage(project, project.name,
        navigation(modules, null), startPage(project, modules, index)));

    static foreach (file; ["simple.css", "style.css", "icons.css", "page.js"])
    {
        write(buildPath(output, file), import(file));
    }
    write(buildPath(output, "fonts.css"), embedFonts());
}

/// Returns: The style sheet with the fonts, which contains the files.
private string embedFonts()
{
    string result = import("fonts.css");
    static foreach (file; ["noto-sans.woff2", "noto-sans-italic.woff2", "noto-sans-mono.woff2"])
    {
        result = result.replace(`url("` ~ file ~ `")`, `url("data:font/woff2;base64,`
            ~ Base64.encode(cast(immutable(ubyte)[]) import(file)).idup ~ `")`);
    }
    return result;
}

private string createPage(Project project, string title, string navigation, string content)
{
    // The content is last, as it can contain the text of the other placeholders.
    return import("page.html").replace("{title}", title).replace("{project}", project.name)
        .replace("{navigation}", navigation).replace("{content}", content);
}

private string startPage(Project project, const Module[] modules, const Index index)
{
    auto result = appender!string();
    result ~= "<p>" ~ escape(project.description) ~ "</p>\n" ~ componentList(modules, index)
        ~ "<h2>Modules</h2>\n<table class=\"index\">\n<tbody>\n";
    foreach (each; modules)
    {
        result ~= "<tr><td><a href=\"" ~ each.page ~ "\">" ~ breakable(each.name) ~ "</a></td><td>"
            ~ escape(each.summary) ~ "</td></tr>\n";
    }
    result ~= "</tbody>\n</table>\n";
    return result[];
}

/// Allow line breaks after the dots of a name.
private string breakable(string name)
{
    return name.replace(".", ".<wbr>");
}

/// Create the table with all components, or return null for a package without components.
private string componentList(const Module[] modules, const Index index)
{
    auto rows = appender!string();
    const hasBase = modules.any!(each => each.hardware.any!(component => component.base.length != 0));
    foreach (each; modules)
    {
        const links = Links(each, index);
        foreach (component; each.hardware.filter!(other => other.kind == "component"))
        {
            const symbol = each.symbols.find!(other => other.anchor == component.anchor)[0];
            rows ~= "<tr><td><a href=\"" ~ each.page ~ "\">" ~ breakable(each.name)
                ~ "</a></td><td><a data-kind=\"component\" href=\"" ~ each.page ~ "#" ~ component.anchor
                ~ "\">" ~ component.anchor ~ "</a> <code class=\"d\">"
                ~ highlight(escape(component.parameters)) ~ "</code></td>";
            if (hasBase)
            {
                rows ~= "<td><code class=\"d\">"
                    ~ highlight(escape(component.base), (name) => links.find(name)) ~ "</code></td>";
            }
            rows ~= "<td>" ~ escape(symbol.summary) ~ "</td></tr>\n";
        }
    }
    if (rows[].length == 0)
        return null;
    return "<h2>Components</h2>\n<table class=\"index\">\n<thead><tr><th>Module</th><th>Name</th>"
        ~ (hasBase ? "<th>Base</th>" : "") ~ "<th>Description</th></tr></thead>\n<tbody>\n"
        ~ rows[] ~ "</tbody>\n</table>\n";
}

/**
 * Create the tree of all modules. Packages are in front of modules.
 *
 * Params:
 *     modules = all modules
 *     current = the name of the current module, or null for the start page
 *     parent = the name of the package whose content is created, including the dot at the end
 */
private string navigation(const Module[] modules, string current, string parent = null)
{
    string[] names;
    foreach (each; modules.filter!(each => each.name.startsWith(parent)))
    {
        const name = each.name[parent.length .. $].findSplitBefore(".")[0];
        if (!names.canFind(name))
            names ~= name;
    }
    bool isPackage(string name) => modules.any!(each => each.name.startsWith(parent ~ name ~ "."));
    names.sort!((a, b) => isPackage(a) != isPackage(b) ? isPackage(a) : icmp(a, b) < 0);

    auto result = appender!string();
    result ~= "<ul>\n";
    foreach (name; names)
    {
        const kind = isPackage(name) ? "package" : "module";
        auto module_ = modules.find!(each => each.name == parent ~ name);
        if (module_.empty)
            result ~= "<li><span class=\"package\" data-kind=\"package\">" ~ name ~ "</span>";
        else
            result ~= "<li><a" ~ (parent ~ name == current ? " class=\"current\"" : "") ~ " data-kind=\""
                ~ kind ~ "\" href=\"" ~ module_[0].page ~ "\">" ~ name ~ "</a>";
        if (isPackage(name))
            result ~= navigation(modules, current, parent ~ name ~ ".");
        result ~= "</li>\n";
    }
    result ~= "</ul>\n";
    return result[];
}

/// Add the kinds of the declarations, links to other declarations and the colors of the code.
private string completeContent(string content, const Module current, const Index index)
{
    const links = Links(current, index);

    // The theme starts a paragraph wherever text can follow. It is empty if there is none.
    enum emptyParagraph = ctRegex!`<p>\s*(?=</?(?:p|h\d|div|pre|table|ul|ol|li|td|section|article)\b)`;
    content = content.replaceAll(emptyParagraph, "");

    // Ddoc uses the line endings of Windows. A browser shows two lines if an element ends between them.
    content = content.replace("\r\n", "\n");
    content = removeEntries(content, (anchor) => current.hardware.canFind!(each => isReplaced(anchor, each)));
    foreach (each; current.hardware)
    {
        content = insertSignals(content, each);
    }
    foreach (symbol; current.symbols.filter!(each => each.kind == "enum"))
    {
        content = tabulateValues(content, symbol.anchor);
    }
    content = markInternal(content, (anchor) {
        const symbol = index.find(current.name, anchor);
        return symbol && symbol.isInternal;
    });

    string kindOf(Captures!string match)
    {
        // Ddoc adds a number to the anchors of overloads.
        const anchor = match[1].replaceAll(ctRegex!`\.\d+$`, "");
        // The members of a mixin are not in the description of the compiler.
        const symbol = index.find(current.name, anchor);
        return "=\"" ~ (symbol ? symbol.kind : anchor.endsWith(".this") ? "constructor" : "other") ~ "\"";
    }

    string link(Captures!string match)
    {
        // Ddoc emphasizes the name of the declaration to which the comment belongs.
        const name = match[1].replaceAll(ctRegex!`</?strong>`, "");

        // The comment belongs to the previous declaration on the page.
        enum anchorStart = `<span class="anchor" id="`;
        const position = match.pre.lastIndexOf(anchorStart);
        const anchor = position < 0 ? null
            : match.pre[position + anchorStart.length .. $].findSplitBefore(`"`)[0]
                .replaceAll(ctRegex!`\.\d+$`, "");
        const target = links.find(name, anchor);
        const code = "<code>" ~ name ~ "</code>";
        return target ? "<a href=\"" ~ target ~ "\">" ~ code ~ "</a>" : code;
    }

    string color(Captures!string match)
    {
        return match[1] ~ highlight(match[2], (name) => links.find(name)) ~ match[3];
    }

    // Ddoc only writes the name of an enum member, which is already in the heading. If members share a comment,
    // the heading gets all of their names.
    string formatHeading(Captures!string match)
    {
        const symbol = index.find(current.name, match[1]);
        if (!symbol || symbol.kind != "value")
            return match.hit;
        auto anchors = match[2].matchAll(ctRegex!`<span class="anchor" id="([^"]*)"[^>]*></span>`);
        const names = anchors.map!(each => "<a href=\"#" ~ each[1] ~ "\">"
            ~ each[1][each[1].lastIndexOf('.') + 1 .. $] ~ "</a>").join(", ");
        return "<header><h3 data-kind=\"value\">" ~ names ~ "</h3></header>\n<div class=\"signature\">"
            ~ anchors.map!(each => each.hit).join ~ "</div>";
    }

    // The parameters for the location of the caller in the previous signature
    string[] locations;

    string formatRow(Captures!string row)
    {
        return (locations.canFind(row[2]) ? "<tr class=\"location\">" : "<tr>") ~ row[1];
    }

    // Formats a signature or the table of the parameters, which is after the signature.
    string formatEntry(Captures!string match)
    {
        if (!match[1])
        {
            const table = match.hit.replaceAll!formatRow(ctRegex!`<tr>(<td><code>[^<]*?(\w+)</code>)`);
            return table.canFind("<tr>") ? table
                : table.replace(`class="group"`, `class="group location"`);
        }
        locations = locationNames(match[2]);

        const anchor = match[2].matchFirst(ctRegex!`id="([^"]*?)(?:\.\d+)?"`);
        const types = anchor ? current.types.get(anchor[1], null) : null;

        // If the complete name of a type is known, there is no link to another one with the same name.
        string findType(string name)
        {
            if (name.canFind("."))
                return links.findQualified(name);
            return name in types ? links.findQualified(types[name]) : links.find(name);
        }

        // Ddoc only writes the visibility of functions and variables.
        string addVisibility(Captures!string declaration)
        {
            const symbol = index.find(current.name, declaration[2]);
            const visibility = symbol ? symbol.visibility : null;
            return declaration[1] ~ (visibility && declaration[3] != visibility ? visibility ~ " " : "")
                ~ declaration[3];
        }

        string signature = match[2].replaceAll!addVisibility(
            ctRegex!`(<span class="anchor" id="([^"]*)"[^>]*></span>)\s*(\w*)`);
        auto hardware = current.hardware.find!(each => anchor && each.anchor == anchor[1]);
        if (!hardware.empty)
        {
            // Ddoc does not write the attribute, which is either `@component` or `@port`.
            signature = signature.replaceFirst("</span>", "</span>@" ~ hardware[0].kind ~ " ");

            // The compiler adds this base class to all components which do not specify one.
            if (hardware[0].base.length == 0)
                signature = signature.replace(": daiku.core.component.Component", "");
        }

        // The outline shows a part of the signature next to the name.
        string addDetail(Captures!string declaration)
        {
            const symbol = index.find(current.name, declaration[2]);
            const detail = symbol ? shortSignature(declaration[4], symbol.kind) : null;
            return declaration[1] ~ (detail ? " data-type=\"" ~ detail.replace("\"", "&quot;") ~ "\"" : "")
                ~ declaration[3] ~ declaration[4];
        }

        signature = signature.replaceAll!addDetail(ctRegex!(
            `(<span class="anchor" id="([^"]*)"[^>]*)(></span>)(.*?)(?=<span class="anchor"|$)`, "s"));
        return match[1] ~ formatSignatures(signature, &findType) ~ match[3];
    }

    enum heading = ctRegex!(`<header><h3 data-kind="@([^"]*)@">.*?</h3></header>\s*`
        ~ `<div class="signature"><code class="signature d">(.*?)</code></div>`, "s");
    return content.replaceAll!formatHeading(heading)
        .replaceAll!formatEntry(ctRegex!(`(<code class="signature d">)(.*?)(</code>)`
            ~ `|<h4 class="group">Parameters</h4><table class="parameters">.*?</table>`, "s"))
        .replaceAll!color(ctRegex!(`(<code class="d">)(.*?)(</code>)`, "s"))
        .replaceAll!kindOf(ctRegex!`="@([^"@]*)@"`)
        .replaceAll!link(ctRegex!`<code class="reference">(.*?)</code>`);
}

/// Replace the entries of all members of an enum by a table.
private string tabulateValues(string content, string anchor)
{
    const start = content.findEntry(anchor);
    if (start < 0)
        return content;
    const end = endOfEntry(content, start);
    const offset = content[start .. end].indexOf(membersStart);
    if (offset < 0)
        return content;

    auto rows = appender!string();
    const first = start + offset + membersStart.length;
    size_t position = first;
    while (true)
    {
        const next = content[position .. end].indexOf(entryStart);
        if (next < 0)
            break;
        const entryEnd = endOfEntry(content, position + next);
        const entry = content[position + next .. entryEnd];
        position = entryEnd;

        // Members which share a comment also share the cell.
        auto names = entry.findSplitBefore(`<div class="body">`)[0]
            .matchAll(ctRegex!`<span class="anchor" id="([^"]*)"`).map!(match => match[1]).array;
        foreach (index, name; names)
        {
            rows ~= "<tr class=\"anchor\" id=\"" ~ name ~ "\" data-declaration=\"value\"><td class=\"name\">"
                ~ "<code data-kind=\"value\">" ~ name[name.lastIndexOf('.') + 1 .. $] ~ "</code></td>";
            if (index == 0)
                rows ~= "<td rowspan=\"" ~ names.length.to!string ~ "\">" ~ bodyOfEntry(entry, name) ~ "</td>";
            rows ~= "</tr>\n";
        }
    }
    const sectionEnd = position + content[position .. end].indexOf("</section>") + "</section>".length;
    return content[0 .. start + offset] ~ "<h4 class=\"group\">Values</h4>\n<table class=\"signals values\">\n<tbody>\n"
        ~ rows[] ~ "</tbody>\n</table>\n" ~ content[sectionEnd .. $];
}

/// Add the tables with the signals to the entry of a component or a port.
private string insertSignals(string content, const Hardware hardware)
{
    const start = content.findEntry(hardware.anchor);
    if (start < 0)
        return content;
    const end = endOfEntry(content, start);
    const members = content[start .. end].indexOf(membersStart);
    const position = start + (members < 0 ? content[start .. end].lastIndexOf("</div>") : members);

    auto tables = appender!string();
    tables ~= signalTable("Ports", hardware, ["input", "output"]);
    tables ~= signalTable("Registers", hardware, ["register"]);
    tables ~= signalTable("Children", hardware, ["child"]);
    return content[0 .. position] ~ tables[] ~ content[position .. $];
}

private string signalTable(string title, const Hardware hardware, string[] kinds)
{
    auto signals = hardware.signals.filter!(each => kinds.canFind(each.kind)).array;
    if (signals.length == 0)
        return null;
    const hasDirection = kinds.canFind("input");
    const hasComment = signals.any!(each => each.comment.length != 0);
    const internal = signals.any!(each => !each.isInternal) ? "" : " internal";

    auto result = appender!string();
    result ~= "<h4 class=\"group" ~ internal ~ "\">" ~ title ~ "</h4>\n<table class=\"signals" ~ internal ~ "\">\n<thead><tr><th>Name</th>"
        ~ (hasDirection ? "<th>Direction</th>" : "") ~ "<th>Type</th>"
        ~ (hasComment ? "<th>Description</th>" : "") ~ "</tr></thead>\n<tbody>\n";
    foreach (each; signals)
    {
        const type = escape(each.type);
        result ~= "<tr class=\"anchor" ~ (each.isInternal ? " internal" : "") ~ "\" id=\"" ~ hardware.anchor ~ "." ~ each.name
            ~ "\" data-declaration=\"" ~ each.kind ~ "\" data-type=\"" ~ type.replace("\"", "&quot;")
            ~ "\"><td class=\"name\"><code data-kind=\"" ~ each.kind ~ "\">" ~ each.name ~ "</code></td>";
        if (hasDirection)
            result ~= "<td>" ~ each.kind ~ (each.isRegister ? " register" : "") ~ "</td>";
        result ~= "<td><code class=\"d\">" ~ type ~ "</code></td>";
        if (hasComment)
            result ~= "<td>" ~ each.html ~ "</td>";
        result ~= "</tr>\n";
    }
    result ~= "</tbody>\n</table>\n";
    return result[];
}

private string escape(string text)
{
    return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;");
}

unittest
{
    const first = Module("a", null, null, [Symbol("f", "f", "function")]);
    const second = Module("a.b", null, null, [Symbol("g", "g", "function"),
        Symbol("h", "h", "struct", null, null, "private", true)]);
    const index = new Index([first, second]);
    assert(completeContent(`<h3 data-kind="@f@"></h3><code class="reference">g</code>`, first, index)
        == `<h3 data-kind="function"></h3><a href="a.b.html#g"><code>g</code></a>`);
    assert(completeContent(`<article class="entry"><code class="signature d"><span class="anchor" id="h"></span>`
        ~ `struct</code></article>`, second, index).canFind(`<article class="entry internal">`));
    assert(completeContent(`<code class="signature d"><span class="anchor" id="h"></span>struct h;</code>`, second,
        index).canFind(`<span class="keyword">private</span> <span class="keyword">struct</span>`));

    // The base class of a component is only visible if it was specified.
    auto top = Module("d", null, null, [Symbol("T", "T", "component")], [Hardware("T", "component")]);
    enum signature = `<code class="signature d"><span class="anchor" id="T"></span>`
        ~ `class <strong>T</strong>: daiku.core.component.Component;</code>`;
    assert(!completeContent(signature, top, new Index([top])).canFind("Component"));
    assert(completeContent(signature, top, new Index([top])).canFind(`<span class="attribute">@component</span> `));
    top.hardware[0].base = "Component";
    assert(completeContent(signature, top, new Index([top])).canFind("Component"));

    assert(completeContent("<div><p>\n<p>a<pre>b</pre><p> </div>", second, index)
        == "<div><p>a<pre>b</pre></div>");
    assert(completeContent("<code class=\"d\">// a\r\nb</code>", second, index).canFind("// a</span>\n"));

    // Two members of an enum with the same comment
    const third = Module("c", null, null, [Symbol("a", "E.a", "value"), Symbol("b", "E.b", "value")]);
    assert(completeContent(`<header><h3 data-kind="@E.a@"><a href="#E.a">a</a></h3></header>`
        ~ `<div class="signature"><code class="signature d"><span class="anchor" id="E.a"></span>`
        ~ `<strong>a</strong><br><span class="anchor" id="E.b"></span><strong>b</strong><br></code></div>`,
        third, new Index([third]))
        == `<header><h3 data-kind="value"><a href="#E.a">a</a>, <a href="#E.b">b</a></h3></header>` ~ "\n"
        ~ `<div class="signature"><span class="anchor" id="E.a"></span><span class="anchor" id="E.b"></span></div>`);
}

unittest
{
    static string entry(string anchor, string members = null)
    {
        return `<article class="entry"><span id="` ~ anchor ~ `"></span><div class="body">text` ~ members
            ~ `</div></article>`;
    }

    static string members(string content) => `<section class="members">` ~ content ~ `</section>`;

    // The members `a` and `b` have the same comment.
    enum values = `<article class="entry"><span class="anchor" id="E.a"></span><span class="anchor" id="E.b"></span>`
        ~ `<div class="body">text</div></article>`;
    const enumeration = tabulateValues(entry("E", members(values)) ~ entry("F"), "E");
    assert(!enumeration.canFind("section") && enumeration.canFind(`<td rowspan="2">text</td>`));
    assert(enumeration.canFind(`id="E.b"`) && enumeration.endsWith(entry("F")));

    // The table is after the text of the entry, and before its members.
    const hardware = Hardware("A", "component", [Signal("clk", "input", false, "Clk", "Uses", "<b>Uses</b>")]);
    const table = signalTable("Ports", hardware, ["input"]);
    assert(table.canFind(`<code class="d">Clk</code>`) && table.canFind(`id="A.clk"`));
    assert(table.canFind(`<td><b>Uses</b></td>`));
    assert(insertSignals(members(entry("A", members(entry("A.y"))) ~ entry("B")), hardware)
        == members(entry("A", table ~ members(entry("A.y"))) ~ entry("B")));
    assert(insertSignals(entry("A"), hardware) == entry("A", table));
}

unittest
{
    import std.algorithm : count;

    const modules = [Module("a.b"), Module("a.b.c"), Module("a.b.d"), Module("a.e.f"), Module("g")];
    const result = navigation(modules, "a.b.c");
    assert(result.count("<ul>") == result.count("</ul>"));
    assert(result.count("<li>") == result.count("</li>") && result.count("<li>") == 7);
    assert(result.count("class=\"current\"") == 1);

    // The package `b` is in front of the module `a`.
    const sorted = navigation([Module("a"), Module("b.c"), Module("B2")], null);
    assert(sorted.indexOf(">b<") < sorted.indexOf(">a<") && sorted.indexOf(">a<") < sorted.indexOf(">B2<"));
}

unittest
{
    auto module_ = Module("a", null, null, [Symbol("Top", "Top", "component", "Text")]);
    assert(componentList([module_], new Index([module_])) is null);
    module_.hardware = [Hardware("Stream", "port"), Hardware("Top", "component", null, "(uint N)")];
    const result = componentList([module_], new Index([module_]));
    assert(result.canFind(`href="a.html#Top"`) && !result.canFind("Stream") && !result.canFind("Base"));
}
