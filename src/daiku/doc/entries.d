/// Finds and removes the entries of declarations in the output of Ddoc.
module daiku.doc.entries;

import std.algorithm : any, findSplitBefore, map;
import std.array : appender;
import std.regex : ctRegex, matchAll, replaceAll;
import std.string : indexOf, lastIndexOf, strip;

/// The start of an entry in the output of Ddoc, see `daiku.ddoc`
enum entryStart = `<article class="entry">`;

///
enum entryEnd = "</article>";

/// The start of the list with all members of an entry
enum membersStart = `<section class="members">`;

/// Returns: The position after the end of the entry which starts at `start`.
size_t endOfEntry(string content, size_t start)
{
    size_t depth;
    size_t position = start;
    while (true)
    {
        const end = content.indexOf(entryEnd, position);
        if (end < 0)
            return content.length;
        const next = content.indexOf(entryStart, position);
        if (next >= 0 && next < end)
        {
            depth++;
            position = next + entryStart.length;
            continue;
        }
        depth--;
        position = end + entryEnd.length;
        if (depth == 0)
            return position;
    }
}

/// Remove all entries whose declarations are not wanted.
string removeEntries(string content, scope bool delegate(string) isRemoved)
{
    auto result = appender!string();
    size_t position;
    while (true)
    {
        const start = content.indexOf(entryStart, position);
        if (start < 0)
            break;
        const end = endOfEntry(content, start);
        const header = content[start .. end].findSplitBefore(`<div class="body">`)[0];
        auto anchors = header.matchAll(ctRegex!`id="([^"]*?)(?:\.\d+)?"`).map!(match => match[1]);
        const isWanted = anchors.empty || anchors.any!(anchor => !isRemoved(anchor));
        const next = isWanted ? start + entryStart.length : end;
        result ~= content[position .. isWanted ? next : start];
        position = next;
    }
    result ~= content[position .. $];
    return result[].replaceAll(ctRegex!(`<section class="members">\s*</section>`), "");
}

/// Add the class `internal` to all entries whose declarations are all private or only visible in the package.
string markInternal(string content, scope bool delegate(string) isInternal)
{
    auto result = appender!string();
    size_t position;
    while (true)
    {
        const start = content.indexOf(entryStart, position);
        if (start < 0)
            break;
        const next = start + entryStart.length;
        const header = content[start .. endOfEntry(content, start)].findSplitBefore(`<div class="body">`)[0];

        // Overloads have a number. Their signatures start with the visibility.
        bool isVisible;
        foreach (match; header.matchAll(ctRegex!`<span class="anchor" id="([^"]*?)(\.\d+)?"[^>]*></span>\s*(\w*)`))
        {
            if (match[3] != "private" && match[3] != "package" && (match[2].length || !isInternal(match[1])))
                isVisible = true;
        }
        result ~= content[position .. start];
        result ~= isVisible ? entryStart : `<article class="entry internal">`;
        position = next;
    }
    result ~= content[position .. $];
    return result[];
}

/// Returns: The position of the entry for a declaration, or -1.
ptrdiff_t findEntry(string content, string anchor)
{
    const position = content.indexOf(`id="` ~ anchor ~ `"`);
    return position < 0 ? -1 : content[0 .. position].lastIndexOf(entryStart);
}

/// Returns: The converted comment of a declaration.
string bodyOfEntry(string content, string anchor)
{
    enum bodyStart = `<div class="body">`;
    const start = content.findEntry(anchor);
    if (start < 0)
        return null;
    const entry = content[start .. endOfEntry(content, start)];
    const position = entry.indexOf(bodyStart);
    return position < 0 ? null : entry[position + bodyStart.length .. entry.lastIndexOf("</div>")].strip;
}

unittest
{
    static string entry(string anchor, string members = null)
    {
        return `<article class="entry"><span id="` ~ anchor ~ `"></span><div class="body">text` ~ members
            ~ `</div></article>`;
    }

    static string members(string content) => `<section class="members">` ~ content ~ `</section>`;

    const page = members(entry("A", members(entry("A.x") ~ entry("A.y"))) ~ entry("B", members(entry("B.x"))));
    assert(removeEntries(page, (anchor) => anchor == "A.x" || anchor == "B.x")
        == members(entry("A", members(entry("A.y"))) ~ entry("B")));
    assert(removeEntries(page, (anchor) => anchor == "A") == members(entry("B", members(entry("B.x")))));
    assert(markInternal(`<article class="entry"><span class="anchor" id="A"></span>int`
        ~ `<div class="body"></div></article>` ~ `<article class="entry"><span class="anchor" id="B"></span>`
        ~ `private int<div class="body"></div></article>`, (anchor) => false)
        == `<article class="entry"><span class="anchor" id="A"></span>int<div class="body"></div></article>`
        ~ `<article class="entry internal"><span class="anchor" id="B"></span>private int`
        ~ `<div class="body"></div></article>`);
    assert(bodyOfEntry(page, "B.x") == "text" && bodyOfEntry(page, "C") is null);
}
