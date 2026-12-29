/**
 * Formats the signatures of declarations.
 *
 * Ddoc writes them as they are in the source file. The names of the types are not sufficient to find their
 * declarations, so the links use the complete names from the description of the compiler.
 */
module daiku.doc.signatures;

import std.algorithm : canFind, filter, map, startsWith;
import std.array : appender, array, join, replace;
import std.regex : Captures, ctRegex, matchAll, matchFirst, replaceAll;
import std.string : indexOf, lastIndexOf, strip;

import daiku.doc.highlight;

/// Longer signatures are written in more than one line. This is a little less than the width of a declaration.
private enum maximumLength = 76;

/**
 * Format all signatures of an entry.
 *
 * Params:
 *     content = the signatures as HTML. Each one starts with an element of the class `anchor`.
 *     findType = returns the link to a type, or null. The name is complete if it contains a dot.
 */
string formatSignatures(string content, scope string delegate(string) findType)
{
    auto result = appender!string();
    size_t position;

    void addText(string text)
    {
        text = text.replaceAll(ctRegex!`\s+`, " ").strip;
        if (text.length)
            result ~= formatSignature(text, findType);
    }

    foreach (match; content.matchAll(ctRegex!`<span class="anchor"[^>]*></span>|<br>`))
    {
        addText(content[position .. match.pre.length]);
        position = match.pre.length + match.hit.length;

        // Overloads are separated by a line break. The anchor of a declaration already starts a new line.
        const isLast = content[position .. $].strip.length == 0;
        if (match.hit != "<br>" || (!isLast && !match.post.strip.canStartWithAnchor))
            result ~= match.hit;
    }
    addText(content[position .. $]);
    return result[];
}

/// A parameter which the compiler sets to the location of the caller, for example `string file = __FILE__`
private enum location = ctRegex!(`(\(?)(,?\s*(?:[^,()=]|\([^()]*\))+?(\w+)\s*=\s*`
    ~ `__(?:FILE|FILE_FULL_PATH|LINE|MODULE|FUNCTION|PRETTY_FUNCTION)__)\s*(?=[,)])`);

private enum locationElement = ctRegex!`<span class="location">[^<]*</span>`;

/// Add an element to all parameters for the location of the caller. The page can hide it, including the comma.
private string markLocations(string signature)
{
    return signature.replaceAll(location, `$1<span class="location">$2</span>`)
        .replace(`</span><span class="location">`, "")
        // The next parameter becomes the first one if this one is hidden.
        .replaceAll(ctRegex!`(\(<span class="location">[^<]*)</span>(,\s*)`, "$1$2</span>");
}

private string removeLocations(string signature)
{
    return signature.markLocations.replaceAll(locationElement, "");
}

/// Returns: The names of the parameters which are only used for the location of the caller.
string[] locationNames(string signature)
{
    auto others = signature.removeLocations.matchAll(ctRegex!`\w+`).map!(match => match.hit);
    return signature.matchAll(location).map!(match => match[3]).filter!(name => !others.canFind(name)).array;
}

/**
 * Find the short description of a declaration for the outline.
 *
 * Params:
 *     signature = the signature as it was written by Ddoc
 *     kind = the kind of the declaration
 *
 * Returns:
 * The type of a variable or the parameters of a function. It is null for all other declarations.
 */
string shortSignature(string signature, string kind)
{
    const text = signature.replaceAll(ctRegex!`<(?!/?strong>)[^>]*>`, "").replaceAll(ctRegex!`\s+`, " ").strip
        .removeLocations;
    const start = text.indexOf("<strong>");
    const end = text.indexOf("</strong>");
    if (start < 0 || end < 0)
        return null;
    switch (kind)
    {
        case "field", "variable":
            return text[0 .. start].strip
                .replaceAll(ctRegex!`^(?:(?:private|package(?:\([\w.]+\))?|protected|const|immutable|shared|static|__gshared|ref|override|final) )+`, "");
        case "function", "constructor":
            string rest = text[end + "</strong>".length .. $];
            if (rest.length == 0 || rest[0] != '(')
                return null;
            size_t next = endOfGroup(rest, 0);

            // The parameters of a template are in front of the ones of a function.
            if (next < rest.length && rest[next] == '(')
            {
                rest = rest[next .. $];
                next = endOfGroup(rest, 0);
            }
            return rest[0 .. next];
        default:
            return null;
    }
}

private bool canStartWithAnchor(string text)
{
    return text.startsWith(`<span class="anchor"`);
}

private string formatSignature(string text, scope string delegate(string) findType)
{
    // Ddoc writes the complete name of a base class.
    string[string] shortened;
    string shorten(Captures!string match)
    {
        const link = findType(match.hit);
        if (!link)
            return match.hit;
        const name = match.hit[match.hit.lastIndexOf('.') + 1 .. $];
        shortened[name] = link;
        return name;
    }

    text = text.replaceAll!shorten(ctRegex!`\b[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)+`);
    return highlight(breakParameters(text.markLocations), (name) => shortened.get(name, findType(name)));
}

/// Write the constraint of a long signature to its own line. If this is not sufficient, also every parameter.
private string breakParameters(string text)
{
    static size_t lengthOf(string text) => text.replaceAll(locationElement, "")
        .replaceAll(ctRegex!`<[^>]*>|&\w+;`, "").length;

    static string breakLocations(Captures!string match) => match.hit.replaceAll(ctRegex!`,\s*`, ",\n    ");

    if (lengthOf(text) <= maximumLength)
        return text;

    // Ddoc does not emphasize the name of a constructor.
    auto name = text.matchFirst(ctRegex!`</strong>|\bthis(?=\()`);
    size_t start = name.empty ? text.length : name.pre.length + name.hit.length;
    if (start >= text.length || text[start] != '(')
        return text;

    // The parameters of a template are in front of the ones of a function.
    size_t end = endOfGroup(text, start);
    if (end < text.length && text[end] == '(')
    {
        start = end;
        end = endOfGroup(text, start);
    }
    const constraint = text[end .. $].indexOf(" if (");
    if (constraint >= 0)
        text = text[0 .. end + constraint] ~ "\n    " ~ text[end + constraint + 1 .. $];
    if (lengthOf(text[0 .. constraint < 0 ? $ : end + constraint]) <= maximumLength)
        return text;

    string[] parameters;
    size_t depth;
    size_t position = start + 1;
    foreach (index; start + 1 .. end - 1)
    {
        const rest = text[index .. $];
        if ("([{".canFind(text[index]) || rest.startsWith("<span "))
            depth++;
        else if (")]}".canFind(text[index]) || rest.startsWith("</span>"))
            depth--;
        else if (text[index] == ',' && depth == 0)
        {
            parameters ~= text[position .. index].strip;
            position = index + 1;
        }
    }
    parameters ~= text[position .. end - 1].strip;
    return text[0 .. start] ~ "(\n    " ~ parameters.join(",\n    ").replaceAll!breakLocations(locationElement) ~ "\n)" ~ text[end .. $].replace("\n    if", "\nif");
}

/// Returns: The position after the parenthesis which closes the one at `start`.
private size_t endOfGroup(string text, size_t start)
{
    size_t depth;
    foreach (index; start .. text.length)
    {
        if (text[index] == '(')
            depth++;
        else if (text[index] == ')' && --depth == 0)
            return index + 1;
    }
    return text.length;
}

unittest
{
    string find(string name) => name == "a.b.Value" || name == "Value" ? "b.html#Value" : null;

    static string plain(string html) => html.replaceAll(ctRegex!`</?(?:span|strong|a)\b[^>]*>`, "");

    enum anchor = `<span class="anchor" id="f"></span>`;
    enum link = `<span class="variable"><a href="b.html#Value">Value</a></span>`;
    const result = formatSignatures(anchor ~ "class <strong>f</strong>: a.b.Value;\n<br>", &find);
    assert(result.canFind(link) && plain(result) == "class f: Value;");

    // Names of other packages remain complete. The declaration does not have a link to itself.
    assert(plain(formatSignatures("std.x.Big <strong>Value</strong>();", &find)) == "std.x.Big Value();");
    assert(!formatSignatures("struct <strong>Value</strong>;", &find).canFind("<a "));

    // Overloads
    assert(plain(formatSignatures(anchor ~ "int f();\n<br>int f(int);\n<br>", &find))
        == "int f();<br>int f(int);");
}

unittest
{
    enum text = "<strong>function_</strong>(T)(T firstParameter, void delegate(int, int) second = [1, 2], "
        ~ "string file) const if (is(T == int));";
    assert(breakParameters(text) == "<strong>function_</strong>(T)(\n    T firstParameter,\n"
        ~ "    void delegate(int, int) second = [1, 2],\n    string file\n) const\nif (is(T == int));");
    assert(breakParameters("pure @safe this(T...)(T uuidData) if (uuidData.length == 16 && allSatisfy!(isIntegral, T));")
        == "pure @safe this(T...)(T uuidData)\n    if (uuidData.length == 16 && allSatisfy!(isIntegral, T));");
    assert(breakParameters("<strong>f</strong>(int a)") == "<strong>f</strong>(int a)");
}

unittest
{
    assert(markLocations("f(int a, string file = __FILE__, size_t line = __LINE__)")
        == `f(int a<span class="location">, string file = __FILE__, size_t line = __LINE__</span>)`);
    assert(markLocations("f(int line = __LINE__, A...)(lazy A args)")
        == `f(<span class="location">int line = __LINE__, </span>A...)(lazy A args)`);

    assert(removeLocations("f(T)(T a = g(1, 2), string file = __FILE__,\n    size_t line = __LINE__) if (is(T));")
        == "f(T)(T a = g(1, 2)) if (is(T));");
    assert(removeLocations("f(int line = __LINE__, string name = __MODULE__, A...)(lazy A args)")
        == "f(A...)(lazy A args)");
    assert(removeLocations("this(string a, const(char)[] file = __FILE__, Throwable next = null)")
        == "this(string a, Throwable next = null)");
    assert(removeLocations("f(string file = __FILE__)") == "f()");

    // Other arguments remain.
    assert(removeLocations("f(int a = __LINE__ + 1, string file)") == "f(int a = __LINE__ + 1, string file)");

    // The parameter of the second overload has to be specified.
    assert(locationNames("f(string file = __FILE__, size_t line = __LINE__); g(string file);") == ["line"]);

    // Hidden parameters do not count for the length of a signature.
    enum first = "<strong>f</strong>(immutable(string)[] firstParameterWithLongName, ";
    assert(!breakParameters(markLocations(first ~ "string file = __FILE__)")).canFind("\n"));
    assert(breakParameters(markLocations(first ~ "int secondParameter, string file = __FILE__, int c)"))
        == "<strong>f</strong>(\n    immutable(string)[] firstParameterWithLongName,\n    int secondParameter"
        ~ `<span class="location">,` ~ "\n    string file = __FILE__</span>,\n    int c\n)");
}

unittest
{
    assert(shortSignature("const Kind <strong>kind</strong>;\n<br>", "field") == "Kind");
    assert(shortSignature("package(a.b) static int <strong>x</strong>;", "variable") == "int");
    assert(shortSignature("static T <strong>f</strong>(T)(T a, int b = g(1)) if (is(T));", "function")
        == "(T a, int b = g(1))");
    assert(shortSignature("<strong>this</strong>(int a);", "constructor") == "(int a)");
    assert(shortSignature("class <strong>C</strong>(T);", "class") is null);
}
