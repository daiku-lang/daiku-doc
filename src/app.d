/// Command line tool which creates the documentation of a dub package.
module app;

import std.file : mkdirRecurse;
import std.getopt : defaultGetoptPrinter, getopt;
import std.stdio : stderr, writefln;

import daiku.doc.compiler;
import daiku.doc.hardware;
import daiku.doc.pages;
import daiku.doc.project;
import daiku.doc.search;
import daiku.doc.symbols;

int main(string[] args)
{
    string compiler = "ldc2";
    string directory = ".";
    string output = "build/doc";
    string[] macros;
    bool isPublicOnly;

    try
    {
        auto options = getopt(args,
            "compiler|c", "Compiler which reads the source files (ldc2)", &compiler,
            "root|r", "Directory of the dub package (the current directory)", &directory,
            "output|o", "Directory for the generated pages (build/doc)", &output,
            "macros|m", "File with additional Ddoc macros. Can be used more than once", &macros,
            "no-internal", "Leave out private declarations. Otherwise the reader can show them", &isPublicOnly);
        if (options.helpWanted)
        {
            defaultGetoptPrinter("Usage: dub run daiku-doc -- [options]\n\n"
                ~ "Create the documentation of a dub package and its subpackages.\n", options.options);
            return 0;
        }

        auto project = loadProject(directory, compiler);
        project.macros = macros;
        mkdirRecurse(output);
        auto modules = runCompiler(project, compiler, output, !isPublicOnly);
        auto hardware = readHardware(project.files);
        if (isPublicOnly)
            removeInternal(hardware);
        renderComments(hardware, project, compiler);
        addHardware(modules, hardware);
        writePages(project, modules, output);
        writeSearchData(modules, output);
        writefln("Documented %s modules in %s/index.html", modules.length, output);
        return 0;
    }
    catch (Exception e)
    {
        stderr.writeln("Error: ", e.msg);
        return 1;
    }
}
