/**
 * Writes the data for the search.
 *
 * The files are scripts which set a variable, because browsers do not load JSON files for a page which was
 * opened from the disk.
 */
module daiku.doc.search;

import std.file : write;
import std.json : JSONOptions, JSONValue;
import std.path : buildPath;

import daiku.doc.symbols;

/**
 * Write `index.js` and `text.js`.
 *
 * The first one contains the names of all declarations. The second one contains the complete comments. It is
 * only loaded when somebody uses the search.
 */
void writeSearchData(const Module[] modules, string output)
{
    JSONValue[] index;
    JSONValue[] texts;
    foreach (each; modules)
    {
        add(index, texts, ["name": each.name, "kind": "module", "link": each.page], each.text,
            each.summary);
        foreach (symbol; each.symbols)
        {
            string[string] entry = ["name": symbol.name, "kind": symbol.kind, "module": each.name,
                "link": each.page ~ "#" ~ symbol.anchor];
            if (symbol.parent)
                entry["parent"] = symbol.parent;
            if (symbol.isInternal)
                entry["visibility"] = "internal";
            add(index, texts, entry, symbol.text, symbol.summary);
        }
    }
    write(buildPath(output, "index.js"), toScript("daikuIndex", index));
    write(buildPath(output, "text.js"), toScript("daikuText", texts));
}

private void add(ref JSONValue[] index, ref JSONValue[] texts, string[string] entry, string text,
    string summary)
{
    // The summary is already a part of the index.
    if (text.length > summary.length)
    {
        auto complete = entry.dup;
        complete["text"] = text;
        texts ~= JSONValue(complete);
    }
    entry["summary"] = summary;
    index ~= JSONValue(entry);
}

private string toScript(string name, JSONValue[] values)
{
    return "window." ~ name ~ " = "
        ~ JSONValue(values).toString(JSONOptions.doNotEscapeSlashes) ~ ";\n";
}
