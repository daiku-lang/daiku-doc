/// Reads the source files and the settings of a package from dub.
module daiku.doc.project;

import std.algorithm : startsWith;
import std.array : array;
import std.exception : enforce;
import std.json : JSONType, JSONValue, parseJSON;
import std.path : absolutePath, buildNormalizedPath, buildPath;
import std.process : Config, execute;

/// The package for which the documentation is created.
struct Project
{
    ///
    string name;

    ///
    string description;

    /// The source files of the package and of all subpackages which it uses.
    string[] files;

    /// Compiler options for the import paths and the versions of all packages.
    string[] options;

    /// Files with additional Ddoc macros
    string[] macros;
}

/**
 * Read the description of a package.
 *
 * Params:
 *     directory = the directory of the package
 *     compiler = the compiler for which dub selects the source files
 *
 * Throws:
 * An `Exception` if dub can not read the package.
 */
Project loadProject(string directory, string compiler)
{
    const root = buildNormalizedPath(directory.absolutePath);
    const result = execute(["dub", "describe", "--root=" ~ root, "--compiler=" ~ compiler,
        "--vquiet"], null, Config.stderrPassThrough);
    enforce(result.status == 0, "dub can not read the package in " ~ root);
    return parseProject(parseJSON(result.output), root);
}

private Project parseProject(JSONValue description, string root)
{
    Project project;
    project.name = description["rootPackage"].str;
    foreach (package_; description["packages"].array)
    {
        const path = buildNormalizedPath(package_["path"].str);
        if (package_["name"].str == project.name)
            project.description = package_["description"].str;

        foreach (each; strings(package_, "importPaths"))
        {
            project.options ~= "-I" ~ buildPath(path, each);
        }
        foreach (each; strings(package_, "stringImportPaths"))
        {
            project.options ~= "-J" ~ buildPath(path, each);
        }
        foreach (each; strings(package_, "versions"))
        {
            project.options ~= "-d-version=" ~ each;
        }

        // Only the subpackages are located in the directory of the package.
        if (path != root && !path.startsWith(root ~ "/"))
            continue;
        foreach (file; package_["files"].array)
        {
            if (file["role"].str == "source")
                project.files ~= buildPath(path, file["path"].str);
        }
    }
    return project;
}

private string[] strings(JSONValue object, string key)
{
    import std.algorithm : map;

    auto value = key in object;
    return value && value.type == JSONType.array ? value.array.map!(each => each.str).array : null;
}

unittest
{
    auto project = parseProject(parseJSON(`{
        "rootPackage": "example",
        "packages": [
            {
                "name": "example", "description": "Text", "path": "/work/example/",
                "importPaths": ["src/"], "versions": ["Fast"],
                "files": [
                    {"role": "source", "path": "src/a.d"},
                    {"role": "import", "path": "src/b.d"}
                ]
            },
            {
                "name": "other", "description": "", "path": "/work/example-other/",
                "importPaths": ["source"], "files": [{"role": "source", "path": "source/c.d"}]
            }
        ]
    }`), "/work/example");
    assert(project.description == "Text");
    assert(project.files == ["/work/example/src/a.d"]);
    assert(project.options == ["-I/work/example/src/", "-d-version=Fast",
        "-I/work/example-other/source"]);
}
