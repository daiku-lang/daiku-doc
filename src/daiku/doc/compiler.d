/// Runs the compiler, which creates the pages and the description of all declarations.
module daiku.doc.compiler;

import std.algorithm : canFind, filter, map, sort;
import std.array : appender, array, replace;
import std.conv : text;
import std.exception : enforce;
import std.file : exists, mkdirRecurse, readText, remove, tempDir, write;
import std.json : parseJSON;
import std.path : buildPath;
import std.process : Config, execute, thisProcessID;
import std.regex : ctRegex, matchAll;
import std.string : splitLines;

import daiku.doc.entries;
import daiku.doc.hardware;
import daiku.doc.project;
import daiku.doc.symbols;

/**
 * Create one page for each module.
 *
 * Params:
 *     project = the package
 *     compiler = the compiler, which has to be compatible with LDC
 *     output = directory for the pages
 *     isInternalShown = whether the pages also contain private declarations and the ones which are only
 *         visible in their package. Private declarations need the compiler of Daiku.
 *
 * Returns:
 * All modules for which a page was written, sorted by their names. They only contain the declarations which
 * are on the page. Ddoc does not write a page for modules without comments.
 */
Module[] runCompiler(Project project, string compiler, string output, bool isInternalShown)
{
    const description = temporaryFile(".json");
    scope (exit)
    {
        removeFile(description);
    }

    // The option `-oq` adds the name of the package to the names of the pages.
    runDdoc(compiler, ["-oq", "-Dd=" ~ output, "-X", "-Xf=" ~ description] ~ project.options
        ~ project.files ~ project.macros, isInternalShown ? "DDOC_PRIVATE = $0\n" : null);

    auto descriptions = parseJSON(readText(description)).array.filter!(json => "name" in json).array;
    auto modules = new Module[descriptions.length];
    foreach (index, ref each; modules)
    {
        each = parseModule(descriptions[index]);
        const file = buildPath(output, each.page);
        if (!file.exists)
        {
            each = Module();
            continue;
        }

        // Ddoc also writes declarations which are only visible in their package.
        string page = readText(file);
        if (!isInternalShown)
        {
            page = page.removeEntries((anchor) => each.symbols.canFind!(symbol => symbol.anchor == anchor
                && symbol.isInternal));
            write(file, page);
        }

        // Ddoc decides which declarations are documented.
        bool[string] anchors;
        foreach (match; page.matchAll(ctRegex!`<span class="anchor" id="([^"]*)"`))
        {
            anchors[match[1]] = true;
        }
        each.symbols = each.symbols.filter!(symbol => symbol.anchor in anchors).array;
    }
    modules = modules.filter!(each => each.name.length != 0).array;
    return modules.sort!((a, b) => a.name < b.name).array;
}

/**
 * Convert the comments of all signals to HTML.
 *
 * Ddoc does not write all signals, so they are in no page. The compiler converts them as comments of a
 * temporary module. They have the same markup as all others that way.
 */
void renderComments(HardwareModule[] hardware, Project project, string compiler)
{
    Signal*[] signals;
    foreach (ref each; hardware)
    {
        foreach (ref declaration; each.declarations)
        {
            foreach (ref signal; declaration.signals)
            {
                if (signal.comment.length)
                    signals ~= &signal;
            }
        }
    }
    if (signals.length == 0)
        return;

    auto source = appender!string();
    source ~= "module daikuDocSignals;\n";
    foreach (index, signal; signals)
    {
        foreach (line; signal.comment.splitLines)
        {
            source ~= "/// " ~ line ~ "\n";
        }
        source ~= text("alias signal", index, "_ = int;\n");
    }

    const file = temporaryFile(".d");
    const page = temporaryFile(".html");
    scope (exit)
    {
        removeFile(file);
        removeFile(page);
    }
    write(file, source[]);
    runDdoc(compiler, ["-Df=" ~ page, file] ~ project.macros);

    const content = readText(page);
    foreach (index, signal; signals)
    {
        signal.html = bodyOfEntry(content, text("signal", index, "_")).replace("\r\n", "\n");
    }
}

private void runDdoc(string compiler, string[] options, string macros = null)
{
    const theme = temporaryFile(".ddoc");
    write(theme, import("daiku.ddoc") ~ macros);
    scope (exit)
    {
        removeFile(theme);
    }
    const result = execute([compiler, "-o-", "-D", theme] ~ options, null, Config.stderrPassThrough);
    enforce(result.status == 0, "the compiler can not read the source files\n" ~ result.output);
}

private string temporaryFile(string extension)
{
    return buildPath(tempDir, text("daiku-doc-", thisProcessID, extension));
}

private void removeFile(string file)
{
    if (file.exists)
        remove(file);
}
