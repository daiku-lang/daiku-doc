// Outline, groups, collapsible entries and the search of a reference page. Without this script, a page
// shows all entries in the order of the source file.
"use strict";

const groups = [
    ["Components", ["component"]],
    ["Port types", ["port"]],
    ["Types", ["class", "struct", "union", "interface", "enum"]],
    ["Constructors", ["constructor"]],
    ["Functions", ["function"]],
    ["Templates", ["template"]],
    ["Constants", ["constant"]],
    ["Fields", ["field"]],
    ["Variables", ["variable"]],
    ["Values", ["value"]],
    ["Aliases", ["alias"]],
];

const main = document.querySelector("main");
const entries = [...main.querySelectorAll(".entry")];

function element(name, properties = {}, ...children)
{
    const result = Object.assign(document.createElement(name), properties);
    result.append(...children);
    return result;
}

function headingOf(entry)
{
    return entry.querySelector(":scope > header h3");
}

function kindOf(entry)
{
    return headingOf(entry).dataset.kind;
}

// The options of the menu "View". Each one adds a class to the page, for example `show-internal`, and the style sheet
// hides the elements which match the selector without it. The reader's choice is saved.

const options = [
    { name: "order", title: "Source order", hint: "Otherwise, the declarations are sorted by their kind" },
    { name: "internal", title: "Internal declarations", selector: ".internal",
        hint: "Private declarations, and the ones which are only visible in their package" },
    { name: "constraints", title: "Constraints", selector: ".constraint",
        hint: "Conditions for the parameters of templates" },
    { name: "locations", title: "Locations", selector: ".location",
        hint: "Parameters for the location of the caller, such as file = __FILE__" },
];

function isInternal(entry)
{
    return entry.classList.contains("internal");
}

function isShown(name)
{
    return document.documentElement.classList.contains("show-" + name);
}

function show(name, isVisible)
{
    document.documentElement.classList.toggle("show-" + name, isVisible);
    const input = document.getElementById("show-" + name);
    if (input)
        input.checked = isVisible;
}

function createMenu()
{
    const list = element("div", { className: "options", hidden: true });
    for (const { name, title, selector, hint } of options)
    {
        const input = element("input", { type: "checkbox", id: "show-" + name, checked: isShown(name),
            disabled: selector !== undefined && !main.querySelector(selector) });
        input.addEventListener("change", () => {
            show(name, input.checked);
            localStorage.setItem("daiku-doc-" + name, input.checked);
            if (name === "order")
            {
                sortEntries();
                updateOutline();
            }
        });
        list.append(element("label", { title: hint }, input, title));
    }

    const button = element("button", { className: "action", textContent: "View \u25be", ariaExpanded: "false" });
    const menu = element("span", { className: "menu" }, button, list);
    function open(isOpen)
    {
        list.hidden = !isOpen;
        button.ariaExpanded = isOpen;
    }
    button.addEventListener("click", () => open(list.hidden));
    document.addEventListener("click", (event) => {
        if (menu.contains(list) && !menu.contains(event.target))
            open(false);
    });
    document.addEventListener("keydown", (event) => {
        if (event.key === "Escape" && menu.contains(list) && !list.hidden)
        {
            open(false);
            button.focus();
        }
    });
    return menu;
}

/// A constraint can also be shown for a single declaration.
function setupConstraints()
{
    for (const button of main.querySelectorAll(".constraint button"))
        button.addEventListener("click", () => button.closest(".constraint").classList.add("open"));
}

// Collapsible entries. The outline always shows the same state as the text.

// The items of the outline. More than one entry can have the same item, as overloads are only listed once.
const outlineItems = new Map();

function setOpen(entry, isOpen)
{
    if (!entry.classList.contains("collapsible"))
        return;
    entry.classList.toggle("collapsed", !isOpen);
    const item = outlineItems.get(entry);
    if (item && item.classList.contains("collapsible") && item.entry === entry)
        item.classList.toggle("closed", !isOpen);
}

/// Show the item of an entry in the outline.
function showInOutline(entry)
{
    document.querySelector("#outline .active")?.classList.remove("active");
    const item = outlineItems.get(entry);
    if (!item)
        return;
    const link = item.querySelector(":scope > a");
    link.classList.add("active");
    link.scrollIntoView({ block: "nearest" });
}

function setupEntries()
{
    for (const entry of entries)
    {
        const body = entry.querySelector(":scope > .body");
        if (!body || !body.querySelector(":scope > :not(.summary)"))
            continue;

        // The ports of a component are always visible at first.
        entry.classList.add("collapsible");
        entry.classList.toggle("collapsed", !body.querySelector(":scope > .signals:not(.values)"));
        entry.querySelector(":scope > header").addEventListener("click", (event) => {
            if (event.target.closest("a"))
                return;
            setOpen(entry, entry.classList.contains("collapsed"));
            showInOutline(entry);
        });
    }
}

/// Open an entry and all entries which contain it.
function openPath(entry)
{
    for (let each = entry; each; each = each.parentElement.closest(".entry"))
        setOpen(each, true);
}

function showTarget()
{
    const target = document.getElementById(decodeURIComponent(location.hash.slice(1)));
    const entry = target?.closest(".entry");
    if (!entry)
        return;
    if (target.closest(".internal"))
        show("internal", true);
    openPath(entry);
    showInOutline(entry);
    target.scrollIntoView();
}

// Groups

const originalOrder = [...main.querySelectorAll(".members")]
    .map((list) => [list, [...list.children]]);

function sortByKind()
{
    for (const [list, children] of originalOrder)
    {
        const used = groups
            .map(([title, kinds]) => [title, children.filter((each) => kinds.includes(kindOf(each)))])
            .filter(([, members]) => members.length);
        const rest = children.filter((each) => !used.some(([, members]) => members.includes(each)));
        list.replaceChildren();
        for (const [title, members] of used)
        {
            const heading = element("h2", { textContent: title });
            heading.classList.toggle("internal", members.every(isInternal));
            list.append(heading, ...members);
        }
        list.append(...rest);
    }
}

function sortBySource()
{
    for (const [list, children] of originalOrder)
        list.replaceChildren(...children);
}

function sortEntries()
{
    (isShown("order") ? sortBySource : sortByKind)();
}

// Trees with the outline and the modules

/**
 * Add a button to every item with members, and a button for all of them next to the title.
 *
 * The function `isOpen` returns the state of an item at first, and `toggle` is called to change it.
 */
function setupTree(tree, isOpen, toggle)
{
    const items = [...tree.querySelectorAll("li")].filter((item) => item.querySelector("ul"));
    for (const item of items)
    {
        item.classList.add("collapsible");
        item.classList.toggle("closed", !isOpen(item));
        const button = element("button", { className: "toggle", ariaLabel: "Show or hide the members" });
        button.addEventListener("click", () => toggle(item, item.classList.contains("closed"), true));
        item.prepend(button);
    }
    if (items.length === 0)
        return;
    const button = element("button", { className: "toggle-all", textContent: "\u00b1",
        title: "Show or hide all members" });
    button.addEventListener("click", () => {
        const isAnyClosed = items.some((item) => item.classList.contains("closed"));
        for (const item of items)
            toggle(item, isAnyClosed, false);
    });
    tree.querySelector("h2").append(button);
}

function setupModules()
{
    const tree = document.getElementById("modules");
    const roots = tree.querySelectorAll(":scope > ul > li");
    setupTree(tree, (item) => item.querySelector(".current") !== null
        || (roots.length === 1 && item === roots[0]),
        (item, isOpen) => item.classList.toggle("closed", !isOpen));
}

/// Returns: The anchor without the number of an overload.
function baseOf(id)
{
    return id.replace(/\.\d+$/, "");
}

/// Returns: Whether an anchor belongs to an overload which is already in the outline.
function isListed(anchor)
{
    if (baseOf(anchor.id) === anchor.id)
        return false;
    const first = document.getElementById(baseOf(anchor.id))?.closest(".entry");
    return first && (!isInternal(first) || isInternal(anchor.closest(".entry")));
}

function outlineItem(anchor)
{
    const link = element("a", { href: "#" + anchor.id, textContent: baseOf(anchor.id).split(".").pop() });
    link.dataset.kind = anchor.dataset.declaration;
    if (anchor.dataset.type)
        link.append(element("span", { className: "detail", textContent: anchor.dataset.type }));
    const item = element("li", {}, link);
    item.classList.toggle("internal", isInternal(anchor) || isInternal(anchor.closest(".entry")));
    return item;
}

function outlineOf(list)
{
    const result = element("ul");
    for (const entry of list.querySelectorAll(":scope > .entry"))
    {
        // An entry has more than one declaration if they share a comment. The anchors of overloads end
        // with a number.
        const anchors = new Map([...entry.querySelectorAll(":scope > .signature .anchor")]
            .filter((each) => !isListed(each))
            .map((each) => [each.id, each]));
        const items = [...anchors.values()].map(outlineItem);
        result.append(...items);
        if (items.length === 0)
        {
            // Another entry for an overload
            const anchor = entry.querySelector(":scope > .signature .anchor");
            const first = anchor && document.getElementById(baseOf(anchor.id))?.closest(".entry");
            if (outlineItems.has(first))
                outlineItems.set(entry, outlineItems.get(first));
            continue;
        }
        items[0].entry = entry;
        outlineItems.set(entry, items[0]);

        const signals = [...entry.querySelectorAll(":scope > .body > .signals .anchor")].map(outlineItem);
        const members = entry.querySelector(":scope > .body > .members");
        if (signals.length || members)
        {
            const nested = members ? outlineOf(members) : element("ul");
            nested.prepend(...signals);
            items[0].append(nested);
        }
    }
    return result;
}

function updateOutline()
{
    const list = main.querySelector(":scope > .members");
    if (!list)
        return;
    outlineItems.clear();
    const outline = document.getElementById("outline");
    outline.replaceChildren(element("h2", { textContent: "This module" }), outlineOf(list));
    setupTree(outline, (item) => !item.entry.classList.contains("collapsed"), (item, isOpen, isSingle) => {
        setOpen(item.entry, isOpen);
        if (!isSingle)
            return;
        showInOutline(item.entry);
        if (isOpen)
        {
            openPath(item.entry);
            item.entry.scrollIntoView({ behavior: "smooth" });
        }
    });
}

function setupActions()
{
    if (entries.length === 0)
        return;
    let isCollapsed = true;
    const collapse = element("button", { className: "action", textContent: "Expand all" });
    collapse.addEventListener("click", () => {
        isCollapsed = !isCollapsed;
        collapse.textContent = isCollapsed ? "Expand all" : "Collapse all";
        for (const entry of entries)
            setOpen(entry, !isCollapsed);
    });
    const menu = createMenu();
    const list = menu.querySelector(".options");
    const view = element("div", { id: "view" }, element("h2", { textContent: "View" }));

    // A narrow page has these elements in the bar at the top and in the menu.
    whenNarrow((isNarrow) => {
        if (isNarrow)
        {
            document.querySelector(".bar").append(collapse);
            document.getElementById("navigation").prepend(view);
            view.append(list);
        }
        else
        {
            document.getElementById("actions").append(collapse, menu);
            view.remove();
            menu.append(list);
        }
        list.hidden = !isNarrow;
    });
}

/// Call a function now, and whenever the page becomes narrow or wide. The width is the same as in the style sheet.
function whenNarrow(update)
{
    const query = matchMedia("(max-width: 50rem)");
    query.addEventListener("change", () => update(query.matches));
    update(query.matches);
}

// The sidebar of a narrow page is a menu, which is opened by a button.

function setupSidebar()
{
    const button = document.getElementById("open-menu");
    const sidebar = document.querySelector(".sidebar");
    function open(isOpen)
    {
        document.body.classList.toggle("menu-open", isOpen);
        button.ariaExpanded = isOpen;
    }
    button.addEventListener("click", () => open(!document.body.classList.contains("menu-open")));
    document.addEventListener("click", (event) => {
        // A link can also refer to the current page.
        if (event.target.closest(".sidebar a") || !(sidebar.contains(event.target) || button.contains(event.target)))
            open(false);
    });
    document.addEventListener("keydown", (event) => {
        if (event.key === "Escape")
            open(false);
    });
    whenNarrow(() => open(false));
}

// Theme

function setupTheme()
{
    const root = document.documentElement;
    document.getElementById("theme").addEventListener("click", () => {
        const isDark = root.dataset.theme ? root.dataset.theme === "dark"
            : matchMedia("(prefers-color-scheme: dark)").matches;
        root.dataset.theme = isDark ? "light" : "dark";
        localStorage.setItem("daiku-doc-theme", root.dataset.theme);
    });
}

// Search

function isSubsequence(query, name)
{
    let i = 0;
    for (const c of name)
    {
        if (c === query[i])
            i++;
    }
    return i === query.length;
}

/// The complete name of a declaration, for example `daiku.ir.design.Design.activate`
function qualifiedName(entry)
{
    return [entry.module, entry.parent, entry.name].filter(Boolean).join(".");
}

/// Find declarations. The best results are first.
function searchSymbols(query, index, limit = 20)
{
    const found = [];
    for (const entry of index)
    {
        if (entry.visibility && !isShown("internal"))
            continue;
        const name = entry.name.toLowerCase();
        const full = qualifiedName(entry).toLowerCase();
        let score;
        if (name === query || full.endsWith("." + query))
            score = 0;
        else if (name.startsWith(query))
            score = 1;
        else if (name.includes(query))
            score = 2;
        else if (full.includes(query))
            score = 3;
        else if (query.length > 2 && isSubsequence(query, name))
            score = 4;
        else
            continue;
        found.push({ entry, score });
    }
    found.sort((a, b) => a.score - b.score
        || qualifiedName(a.entry).length - qualifiedName(b.entry).length);
    return found.slice(0, limit).map((each) => each.entry);
}

/// Find comments. Every result has the text around the first match.
function searchTexts(query, texts, limit = 10)
{
    const found = [];
    for (const entry of texts)
    {
        if (entry.visibility && !isShown("internal"))
            continue;
        const position = entry.text.toLowerCase().indexOf(query);
        if (position < 0)
            continue;
        const start = Math.max(0, position - 30);
        found.push({ ...entry,
            summary: (start ? "\u2026" : "") + entry.text.slice(start, position + 60) });
        if (found.length === limit)
            break;
    }
    return found;
}

/// Allow line breaks after the dots of a name.
function breakable(name)
{
    return name.split(/(?<=\.)/).flatMap((part) => [part, element("wbr")]);
}

function resultLink(entry)
{
    const name = qualifiedName(entry);
    const module = entry.module ? entry.module + "." : "";
    const title = element("span", { className: "name" },
        element("span", { className: "module" }, ...breakable(module)),
        ...breakable(name.slice(module.length)));
    title.dataset.kind = entry.kind;
    title.classList.toggle("internal", entry.visibility !== undefined);
    return element("a", { href: entry.link, title: name }, title,
        element("small", { textContent: entry.summary }));
}

function setupSearch()
{
    const input = document.getElementById("search");
    const results = document.getElementById("results");
    const sidebar = document.querySelector(".sidebar");
    let selected = 0;

    function select(position)
    {
        const links = results.querySelectorAll("a");
        if (links.length === 0)
            return;
        selected = (position + links.length) % links.length;
        links.forEach((link, i) => link.classList.toggle("selected", i === selected));
        links[selected].scrollIntoView({ block: "nearest" });
    }

    function update()
    {
        const query = input.value.trim().toLowerCase();
        results.hidden = !query;
        sidebar.classList.toggle("searching", !!query);
        results.replaceChildren();
        if (!query)
            return;
        const symbols = searchSymbols(query, window.daikuIndex || []);
        const shown = new Set(symbols.map((each) => each.link));
        const texts = searchTexts(query, window.daikuText || [])
            .filter((each) => !shown.has(each.link));
        results.append(...symbols.map(resultLink));
        if (texts.length)
            results.append(element("h2", { textContent: "In the text" }), ...texts.map(resultLink));
        if (!symbols.length && !texts.length)
            results.append("Nothing found");
        select(0);
    }

    // The texts are large, so they are only loaded if somebody uses the search.
    input.addEventListener("focus", () => {
        document.head.append(element("script", { src: "text.js", onload: update }));
    }, { once: true });
    input.addEventListener("input", update);
    input.addEventListener("keydown", (event) => {
        if (event.key === "ArrowDown")
            select(selected + 1);
        else if (event.key === "ArrowUp")
            select(selected - 1);
        else if (event.key === "Enter")
            results.querySelector("a.selected")?.click();
        else if (event.key === "Escape")
            input.value = "";
        else
            return;
        event.preventDefault();
        if (event.key === "Escape" || event.key === "Enter")
        {
            input.value = "";
            update();
        }
    });
    results.addEventListener("click", () => {
        input.value = "";
        setTimeout(update);
    });
    document.addEventListener("keydown", (event) => {
        if (event.key === "/" && document.activeElement !== input)
        {
            event.preventDefault();
            input.focus();
        }
    });
}

for (const list of main.querySelectorAll(".members"))
    list.classList.toggle("internal", [...list.children].every(isInternal));
setupEntries();
sortEntries();
updateOutline();
setupTheme();
setupModules();
setupActions();
setupSidebar();
setupConstraints();
setupSearch();
showTarget();
window.addEventListener("hashchange", showTarget);
