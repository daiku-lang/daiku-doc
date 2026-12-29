/// Finds the declarations to which names in comments and signatures refer.
module daiku.doc.links;

import std.algorithm : canFind, max, startsWith;
import std.string : lastIndexOf;

import daiku.doc.symbols;

/// All declarations of all modules, for a fast search.
final class Index
{
    // The declarations of each module
    private const(Symbol)*[string][string] symbols;

    // The links to the declarations which are visible in all modules. It is null for an ambiguous name.
    private string[string] links;

    // For every module, the links to the members of types using only their names
    private string[string][string] visibleMembers;
    private string[string][string] internalMembers;

    ///
    this(const Module[] modules)
    {
        foreach (module_; modules)
        {
            symbols[module_.name] = null;
            foreach (ref symbol; module_.symbols)
            {
                const link = linkTo(module_.name, symbol.anchor);
                symbols[module_.name][symbol.anchor] = &symbol;
                if (!symbol.isInternal)
                    add(links, symbol.anchor, link);
                add((symbol.isInternal ? internalMembers : visibleMembers).require(module_.name), symbol.name, link);
            }
        }
    }

    /// Returns: The declaration, or null.
    const(Symbol)* find(string module_, string anchor) const
    {
        auto all = module_ in symbols;
        return all ? (*all).get(anchor, null) : null;
    }

    private static void add(ref string[string] table, string name, string link)
    {
        table[name] = name in table ? null : link;
    }

    private static string linkTo(string module_, string anchor)
    {
        return module_ ~ ".html#" ~ anchor;
    }
}

/// The links from one module to all others.
struct Links
{
    private const Module current;
    private const Index index;

    /**
     * Find a declaration using its name in a comment.
     *
     * Params:
     *     name = the name in the comment
     *     anchor = the declaration to which the comment belongs. Its parameters and the members of the same
     *         type take precedence.
     *
     * Returns:
     * The link, or null if there is no such declaration, if it is a parameter or if the name is ambiguous.
     */
    string find(string name, string anchor = null) const
    {
        if (current.parameters.get(anchor, null).canFind(name))
            return null;
        foreach (scope_; [anchor, anchor[0 .. max(anchor.lastIndexOf('.'), 0)]])
        {
            if (scope_.length && index.find(current.name, scope_ ~ "." ~ name))
                return Index.linkTo(current.name, scope_ ~ "." ~ name);
        }
        if (name in index.symbols)
            return name ~ ".html";
        if (auto result = findInModule(name))
            return result;

        // Names of members are too common to search for them in other modules.
        if (auto result = index.links.get(name, null))
            return result;

        // Components use this name for their ports.
        enum prefix = "port.";
        return name.startsWith(prefix) ? findInModule(name[prefix.length .. $]) : null;
    }

    /// Find a declaration using its complete name, for example `daiku.ir.node.Value`.
    string findQualified(string name) const
    {
        // The name of the module ends at any of the dots.
        foreach (position, c; name)
        {
            if (c == '.' && index.find(name[0 .. position], name[position + 1 .. $]))
                return Index.linkTo(name[0 .. position], name[position + 1 .. $]);
        }
        return null;
    }

    private string findInModule(string name) const
    {
        // Declarations of the module take precedence over members of a type, and visible members over internal
        // ones.
        if (index.find(current.name, name))
            return Index.linkTo(current.name, name);
        foreach (members; [&index.visibleMembers, &index.internalMembers])
        {
            auto table = current.name in *members;
            auto link = table ? name in *table : null;
            if (link)
                return *link;
        }
        return null;
    }
}

unittest
{
    const first = Module("a", null, null, [Symbol("f", "f", "function"), Symbol("x", "S.x", "field"),
        Symbol("both", "both", "function")]);
    const second = Module("a.b", null, null, [Symbol("g", "g", "function"),
        Symbol("both", "both", "function"), Symbol("x", "x", "variable")]);
    const index = new Index([first, second]);
    assert(Links(first, index).find("a.b") == "a.b.html");
    assert(Links(first, index).find("g") == "a.b.html#g");
    assert(Links(first, index).find("x") == "a.html#S.x");
    assert(Links(second, index).find("S.x") == "a.html#S.x");

    // The declaration of the current module takes precedence, otherwise the name has to be unique.
    assert(Links(second, index).find("both") == "a.b.html#both");
    assert(Links(Module("c"), index).find("both") is null);

    Module third = Module("d", null, null, [Symbol("x", "A.x", "field"), Symbol("x", "B.x", "field"),
        Symbol("f", "B.f", "function")]);
    assert(Links(third, new Index([third])).find("x") is null);
    assert(Links(third, new Index([third])).find("x", "B.f") == "d.html#B.x");
    assert(Links(third, new Index([third])).find("x", "B") == "d.html#B.x");
    third.parameters["B.f"] = ["x"];
    assert(Links(third, new Index([third])).find("x", "B.f") is null);

    assert(Links(first, index).findQualified("a.b.x") == "a.b.html#x");
    assert(Links(first, index).findQualified("a.S.x") == "a.html#S.x");
    assert(Links(first, index).findQualified("a.unknown") is null);
}
