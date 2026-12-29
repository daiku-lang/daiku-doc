/**
 * Finds the ports, registers and children of components.
 *
 * Ddoc does not know the direction of a port, and leaves out ports without a comment. Reflection is only
 * possible for templates with known arguments. So this module reads the source files.
 */
module daiku.doc.hardware;

import std.algorithm : canFind, filter, map;
import std.array : appender, array, join;
import std.file : read;
import std.path : baseName, stripExtension;

import dparse.ast;
import dparse.formatter : format;
import dparse.lexer;
import dparse.parser : parseModule;
import dparse.rollback_allocator : RollbackAllocator;

/// A component, or a struct with a name which is used as a port.
struct Hardware
{
    /// The anchor on the page of the module
    string anchor;

    /// Either `component` or `port`
    string kind;

    /// All signals in the order of the source file
    Signal[] signals;

    /// The parameters of a template, for example `(uint Width)`
    string parameters;

    /// The base class, if it is specified
    string base;
}

/// A port, a register or a child of a component, or a field of a port.
struct Signal
{
    ///
    string name;

    /// `input`, `output`, `register` or `child`
    string kind;

    /// True for an output which is a register
    bool isRegister;

    ///
    string type;

    /// The comment as it was written, including the markup
    string comment;

    /// The comment as HTML
    string html;

    /// True for a register or a child without a comment. They are not visible for the users of a component.
    bool isInternal;
}

/// The components and ports of a module.
struct HardwareModule
{
    /// The complete name
    string name;

    ///
    Hardware[] declarations;
}

/// Read the components and ports in all files.
HardwareModule[] readHardware(string[] files)
{
    auto result = new HardwareModule[files.length];
    foreach (index, file; files)
    {
        result[index] = parseHardware(cast(ubyte[]) read(file), file);
    }

    // Only names of known components are children. The type of all other fields is not known.
    string[] components;
    foreach (each; result)
    {
        foreach (declaration; each.declarations)
        {
            if (declaration.kind == "component")
                components ~= declaration.anchor;
        }
    }
    foreach (ref each; result)
    {
        foreach (ref declaration; each.declarations)
        {
            declaration.signals = declaration.signals
                .filter!(signal => signal.kind != "child" || components.canFind(typeName(signal.type)))
                .array;
        }
    }
    return result;
}

/// Remove all signals which are not visible for the users of a component.
void removeInternal(HardwareModule[] modules)
{
    foreach (ref each; modules)
    {
        foreach (ref declaration; each.declarations)
        {
            declaration.signals = declaration.signals.filter!(signal => !signal.isInternal).array;
        }
    }
}

/// Returns: The name of a type without the template arguments.
string typeName(string type)
{
    import std.algorithm : findSplitBefore;

    return type.findSplitBefore("!")[0];
}

private HardwareModule parseHardware(ubyte[] source, string file)
{
    LexerConfig config;
    config.fileName = file;
    auto cache = StringCache(StringCache.defaultBucketCount);
    RollbackAllocator allocator;

    // The compiler has already reported all errors.
    static void ignore(string, size_t, size_t, string, bool)
    {
    }

    auto syntax = parseModule(getTokensForParser(source, config, &cache), file, &allocator, &ignore);
    scope visitor = new HardwareVisitor(file.baseName.stripExtension);
    visitor.visit(syntax);
    return visitor.result;
}

private final class HardwareVisitor : ASTVisitor
{
    HardwareModule result;

    private struct Attributes
    {
        bool isComponent;
        bool isPort;
        bool isRegister;
        string direction;
    }

    private Attributes attributes;
    private string[] parents;

    // The component or port which contains the current declaration, or null
    private Hardware* current;
    private bool isInPort;
    private string previousComment;

    alias visit = ASTVisitor.visit;

    this(string name)
    {
        result.name = name;
    }

    override void visit(const ModuleDeclaration declaration)
    {
        result.name = declaration.moduleName.identifiers.map!(each => each.text.idup).join(".");
    }

    // The attributes also apply to all declarations in a block: `@input { Bool a; Bool b; }`
    override void visit(const Declaration declaration)
    {
        const outer = attributes;
        scope (exit)
            attributes = outer;
        foreach (each; declaration.attributes)
        {
            if (each.atAttribute is null)
                continue;
            switch (each.atAttribute.identifier.text)
            {
                case "component":
                    attributes.isComponent = true;
                    break;
                case "port":
                    attributes.isPort = true;
                    break;
                case "reg":
                    attributes.isRegister = true;
                    break;
                case "input":
                case "output":
                    attributes.direction = each.atAttribute.identifier.text.idup;
                    break;
                default:
            }
        }
        declaration.accept(this);
    }

    override void visit(const ClassDeclaration declaration)
    {
        visitType(declaration, attributes.isComponent ? "component" : null, false);
    }

    override void visit(const StructDeclaration declaration)
    {
        if (declaration.name.text.length)
            return visitType(declaration, attributes.isPort ? "port" : null, true);

        // The ports of the current component. Other structs without a name do not have a meaning.
        const wasInPort = isInPort;
        isInPort = isInPort || attributes.isPort;
        attributes = Attributes();
        declaration.accept(this);
        isInPort = wasInPort;
    }

    override void visit(const TemplateDeclaration declaration)
    {
        parents ~= declaration.name.text.idup;
        declaration.accept(this);
        parents = parents[0 .. $ - 1];
    }

    override void visit(const VariableDeclaration declaration)
    {
        if (!current || !declaration.type)
            return;
        const type = toText(declaration.type);
        foreach (each; declaration.declarators)
        {
            Signal signal;
            signal.name = each.name.text.idup;
            signal.type = type;
            signal.comment = (each.comment.length ? each.comment : declaration.comment).idup;
            if (signal.comment == "ditto")
                signal.comment = previousComment;
            previousComment = signal.comment;

            signal.isRegister = attributes.isRegister;
            if (isInPort)
                signal.kind = attributes.direction;
            else
                signal.kind = attributes.isRegister ? "register" : "child";

            signal.isInternal = !isInPort && signal.comment.length == 0;
            if (signal.kind)
                current.signals ~= signal;
        }
    }

    // Declarations in functions are not a part of the documentation.
    override void visit(const FunctionBody)
    {
    }

    override void visit(const Unittest)
    {
    }

    private void visitType(T)(const T declaration, string kind, bool isPort)
    {
        const wasInPort = isInPort;
        auto outer = current;
        scope (exit)
        {
            parents = parents[0 .. $ - 1];
            isInPort = wasInPort;
            current = outer;
        }
        parents ~= declaration.name.text.idup;
        attributes = Attributes();
        isInPort = isPort && kind !is null;
        auto hardware = kind ? new Hardware(parents.join("."), kind) : null;
        if (hardware)
        {
            hardware.parameters = toText(declaration.templateParameters);
            static if (is(T == ClassDeclaration))
            {
                if (declaration.baseClassList)
                    hardware.base = toText(declaration.baseClassList.items[0]);
            }
        }
        current = hardware;
        declaration.accept(this);
        if (hardware)
            result.declarations ~= *hardware;
    }
}

private string toText(T)(const T node)
{
    auto result = appender!string();
    if (node)
        format(&result, node);
    return result[];
}

unittest
{
    auto result = parseHardware(cast(ubyte[]) `module a.b;
        @port struct Stream(T)
        {
            @output T data;
            @input Bool ready; /// The receiver can accept data.
        }

        @component extern(Verilog, "fifo") class Fifo(T, uint depth) : Buffer!T
        {
            /// Comment of the struct
            @port struct
            {
                /// The clock
                @input Clk clk;
                /// ditto
                @input Clk other;
                @output
                {
                    Stream!T first, second;
                    @reg UInt!(depth + 1) count;
                }
            }

            /// The state
            @reg Bool state;
            @reg Bool hidden;
            /// A child
            Child!8 child;

            @logic override void update()
            {
                Bool local;
                local = void;
            }
        }

        class Other
        {
            /// Not hardware
            int value;
        }`.dup, "b.d");
    assert(result.name == "a.b");
    assert(result.declarations.length == 2);
    assert(result.declarations[0] == Hardware("Stream", "port", [
        Signal("data", "output", false, "T"),
        Signal("ready", "input", false, "Bool", "The receiver can accept data."),
    ], "(T)"));
    assert(result.declarations[1] == Hardware("Fifo", "component", [
        Signal("clk", "input", false, "Clk", "The clock"),
        Signal("other", "input", false, "Clk", "The clock"),
        Signal("first", "output", false, "Stream!T"),
        Signal("second", "output", false, "Stream!T"),
        Signal("count", "output", true, "UInt!(depth + 1)"),
        Signal("state", "register", true, "Bool", "The state"),
        Signal("hidden", "register", true, "Bool", null, null, true),
        Signal("child", "child", false, "Child!8", "A child"),
    ], "(T, uint depth)", "Buffer!T"));
}
