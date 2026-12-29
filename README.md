# KdlBeef

A [KDL 2.0](https://kdl.dev) parser and writer for the [Beef programming language](https://www.beeflang.org/),
built for UI markup, editor files, and configuration:

- **Spec-compliant.** Passes the entire official KDL 2.0 test suite (from memory, through streams,
  and with `CollectErrors`).
- **Located errors and source positions.** Parse errors carry `file:line:column`; with
  `KdlMetadataMode.Positions`, every node and entry reports its source range for your own semantic
  diagnostics, and `CollectErrors` reports every syntax error in one pass for hot reload.
- **Format preservation.** With `KdlMetadataMode.PreserveStyle`, files round-trip byte for byte,
  regenerating only what you edit while keeping comments, blank lines, quoting, and number bases.
- **Compile-time typed mapping and codegen.** `[KdlObject]` generates reading and writing for classes
  and structs at compile time (including polymorphic `[KdlChildren]` and converters that see
  `(type)` annotations), and `KdlDocument` itself runs inside Beef `[Comptime]` to validate KDL
  assets and emit code at build time.
- **Fast.** Parses at 140–300 MB/s into a document and 180–340 MB/s as events, several times the
  fastest other KDL implementation ([Performance](#performance)).
- **Bounded on untrusted input.** Configurable limits on input size, depth, node/entry count,
  string length, and streaming token size.

The sibling of [TomlBeef](https://github.com/mdsitton/TomlBeef),
[XmlBeef](https://github.com/mdsitton/XmlBeef), [JsonBeef](https://github.com/mdsitton/JsonBeef)
and [YamlBeef](https://github.com/mdsitton/YamlBeef), built on
[FormatCore](https://github.com/mdsitton/FormatCore). See
[docs/architecture.md](docs/architecture.md) and [docs/status.md](docs/status.md).

## Installation

Add KdlBeef to your workspace and to the project that uses it (a local `{Path = "../KdlBeef"}`
works too):

```toml
# BeefSpace.toml
[Projects]
MyApp = {Path = "."}
KdlBeef = {Git = "https://github.com/mdsitton/KdlBeef.git"}
```

```toml
# BeefProj.toml
[Dependencies]
corlib = "*"
KdlBeef = {Git = "https://github.com/mdsitton/KdlBeef.git"}
```

BeefBuild fetches [FormatCore](https://github.com/mdsitton/FormatCore) automatically on the first
build. Linux x64 and Windows x64 are both tested.

## Quick start

Given a `commands.kdl` declaring editor commands and menus:

```kdl
// Editor commands and menus
command undo "Undo" keys="Ctrl+Z" enabled="{CanUndo}"
command redo "Redo" keys="Ctrl+Shift+Z, Ctrl+Y" enabled="{CanRedo}"
command gizmo-rotate "Gizmo: Rotate" viewport-key=E
command exit "Exit" palette=#false

menu "Edit" {
    item undo
    item redo
    separator
    item gizmo-rotate "Rotate"
}
```

read it into a `KdlDocument`, walk its top-level nodes, and pull typed arguments and properties:

```beef
using System;
using KdlBeef;

let doc = scope KdlDocument();
if (doc.ReadFile("commands.kdl") case .Err(let error))
{
	Console.Error.WriteLine($"{error}");            // commands.kdl:4:12: ...
	return;
}

for (let node in doc.Nodes)
{
	switch (node.Name)
	{
	case "command":
		if (node.TryGetString(0, let id) && node.TryGetString(1, let label))
		{
			StringView keys = node.GetString("keys");
			bool inPalette = node.GetBool("palette", true);
			Console.WriteLine($"{id}: \"{label}\" ({keys}, palette={inPalette})");
		}
	case "menu":
		Console.WriteLine($"Menu: {node.GetString(0)}");
		for (let child in node.Children)
		{
			if (child.Name == "separator")
				Console.WriteLine("  ---");
			else if (child.Name == "item" && child.TryGetString(0, let commandId))
				Console.WriteLine($"  {commandId} ({child.GetString(1, commandId)})");
		}
	}
}
```

`KdlParseError` owns nothing and needs no cleanup. In a method that returns
`Result<void, KdlParseError>`, `Try!(doc.ReadFile("commands.kdl"))` propagates errors directly, as
the examples below do.

## Reading documents

`KdlDocument` reads from text (`Read(StringView)`), raw UTF-8 bytes (`ReadBytes`), a `Stream`
(`Read(Stream)`), or a file (`ReadFile`). Nodes (`KdlNode`), entries (`KdlEntry`), and returned
`StringView`s view the document's storage: they stay valid until the document is cleared, read
again, or deleted (and removing a node invalidates handles to it and its subtree; check `IsValid`).

### Recursive trees, entries, and type annotations

KDL's `(type)` annotations work well for tagging domain roles on arguments or properties. Given a
dock layout file (`layouts.kdl`):

```kdl
layout default {
    split horizontal 0.2 {
        group objects (host)left
        split vertical 0.75 {
            group viewport
            group console (host)bottom
        }
    }
}
```

walk the tree recursively and inspect `node.Entries` to read annotations alongside values:

```beef
void ReadLayoutNode(KdlNode node)
{
	switch (node.Name)
	{
	case "split":
		if (node.TryGetString(0, let orientation) && node.TryGetDouble(1, let ratio))
		{
			Console.WriteLine($"split {orientation} ({ratio})");
			for (let child in node.Children)
				ReadLayoutNode(child);
		}
	case "group":
		for (let entry in node.Entries)
		{
			StringView panel = default;
			if (!entry.IsArgument || !entry.Value.TryGetString(out panel))
				continue;
			if (entry.HasAnnotation && entry.Annotation == "host")
				Console.WriteLine($"  host slot: {panel}");
			else
				Console.WriteLine($"  panel: {panel}");
		}
	}
}

let doc = scope KdlDocument();
Try!(doc.ReadFile("layouts.kdl"));
for (let layout in doc.Nodes.Named("layout"))
{
	Console.WriteLine($"Layout: {layout.GetString(0)}");
	for (let child in layout.Children)
		ReadLayoutNode(child);
}
```

Nodes can carry annotations too (`node.HasAnnotation` and `node.Annotation`), and `entry.IsProperty`
with `entry.Key` inspects named properties in source order.

### Hierarchical settings and inspecting `KdlValue`

When a file mixes nested groups and dotted names with arbitrary value types (`settings.kdl`):

```kdl
gi {
    enabled #false
    spacing 2.0
}
engine.max-fps 144
```

walk `node.Children` recursively and switch on `KdlValue` (`.Bool`, `.Integer`, `.Float`,
`.BigInteger`, `.String`, `.Null`):

```beef
void ApplySettingNode(KdlNode node, StringView prefix)
{
	let key = scope String();
	if (!prefix.IsEmpty)
		key.Append(prefix, ".");
	key.Append(node.Name);

	let value = scope String();
	bool hasValue = false;
	for (let entry in node.Entries)
	{
		if (entry.IsProperty)
			continue;
		if (hasValue && !entry.Value.IsNull)
			value.Append(", ");
		switch (entry.Value)
		{
		case .Bool(let v):
			value.Append(v ? "true" : "false");
			hasValue = true;
		case .Integer(let v, let written):
			if (written.IsEmpty) v.ToString(value); else value.Append(written);
			hasValue = true;
		case .Float(let v, let written):
			if (written.IsEmpty) v.ToString(value); else value.Append(written);
			hasValue = true;
		case .BigInteger(let written):
			value.Append(written);
			hasValue = true;
		case .String(let s):
			value.Append(s);
			hasValue = true;
		case .Null:
		}
	}
	if (hasValue)
		Console.WriteLine($"{key} = {value}");

	for (let child in node.Children)
		ApplySettingNode(child, key);
}

let doc = scope KdlDocument();
Try!(doc.ReadFile("settings.kdl"));
for (let node in doc.Nodes)
	ApplySettingNode(node, "");
```

### Named filters and chained lookups

Given a nested UI tree (`ui.kdl`):

```kdl
window title="Inspector" {
    grid columns=2 {
        button "Apply"
        button "Reset"
        row {
            button "Help"
        }
    }
}
```

chain `.Find(...)` calls safely (a missing link yields an empty handle whose `Get*` returns its
fallback), filter siblings with `.Named(...)`, or walk the whole subtree with `.Descendants`:

```beef
let doc = scope KdlDocument();
Try!(doc.ReadFile("ui.kdl"));

// Chained lookups: a missing node or value falls through to the default
int64 columns = doc.Root.Find("window").Find("grid").GetInt64("columns", 1);

// Direct children with a given name
let grid = doc.Root.Find("window").Find("grid");
if (grid.IsValid)
{
	for (let button in grid.Children.Named("button"))
		Console.WriteLine(button.GetString(0));         // Apply, Reset
}

// Tree-wide search, depth first in document order
for (let button in doc.Root.Descendants.Named("button"))
	Console.WriteLine(button.GetString(0));             // Apply, Reset, Help
```

Every typed getter has both an argument-index and a property-key overload: `TryGetString`,
`TryGetInt64`, `TryGetDouble`, `TryGetBool`, and the fallback forms `GetString`, `GetInt64`,
`GetDouble`, `GetBool`. Duplicate property keys follow the KDL spec (the last one wins).

## Source positions and diagnostics

Read with `KdlMetadataMode.Positions` when your own validation needs `file:line:column` locations on
individual nodes and entries. Given a UI style sheet (`theme.kdl`):

```kdl
class card {
    background (token)raised alpha=0.16
    radius (px)4
}
```

both `KdlNode.TryGetSourceRange` and `KdlEntry.TryGetSourceRange` return a `KdlSourceRange` whose
`ToString` formats as `source:line:column`:

```beef
let doc = scope KdlDocument();
doc.ReadConfig.MetadataMode = .Positions;
if (doc.ReadFile("theme.kdl") case .Err(let error))
{
	Console.Error.WriteLine($"{error}");
	return;
}

for (let styleClass in doc.Nodes.Named("class"))
{
	StringView className = default;
	if (!styleClass.TryGetString(0, out className))
	{
		if (styleClass.TryGetSourceRange(let range))
			Console.Error.WriteLine($"{range}: class needs a name");
		continue;
	}
	for (let prop in styleClass.Children)
	{
		for (let entry in prop.Entries)
		{
			if (entry.IsProperty && entry.Key == "alpha")
			{
				double alpha = 0;
				if (!entry.Value.TryGetDouble(out alpha) || alpha < 0 || alpha > 1)
				{
					if (entry.TryGetSourceRange(let range))
						Console.Error.WriteLine($"{range}: {className}.{prop.Name}: alpha must be between 0 and 1");
				}
			}
			else if (entry.HasAnnotation && entry.Annotation != "token" && entry.Annotation != "px")
			{
				if (entry.TryGetSourceRange(let range))
					Console.Error.WriteLine($"{range}: {className}.{prop.Name}: unknown annotation ({entry.Annotation})");
			}
		}
	}
}
```

`ReadFile` fills `SourceName` from the file path automatically when `config.SourceName` is empty;
for in-memory text, pass `KdlReadConfig() { MetadataMode = .Positions, SourceName = "theme.kdl" }`
to `doc.Read`.

**Collecting every syntax error** (for hot reload, editors, and linters): enable `CollectErrors` so
the reader skips past broken nodes and keeps reading the rest of the file. `doc.Errors` lists every
error, and nodes that parsed cleanly remain in `doc.Nodes`:

```beef
let doc = scope KdlDocument();
doc.ReadConfig.MetadataMode = .Positions;
doc.ReadConfig.CollectErrors = true;
if (doc.ReadFile("panel.kdl") case .Err)
{
	for (let error in doc.Errors)
		Console.Error.WriteLine($"{error}");
}
```

`KdlParseError.mMessage` views a per-thread buffer (or the document's storage for `doc.Errors`).
Copy `mMessage`, call `error.Detach()`, or construct a `KdlDiagnostic` when keeping errors beyond
the next failing call or past the document's lifetime.

## Editing files and building documents

### Preserving comments and formatting

Read with `KdlMetadataMode.PreserveStyle` to edit a hand-written file without disturbing its
comments, indentation, string quoting, or integer bases. Given `theme.kdl`:

```kdl
// Studio theme
theme "dark" {
    accent 0x5AB4FF   // primary highlight
    radius 2
}
```

modify values or add children and write it back:

```beef
using System;
using System.IO;
using KdlBeef;

let doc = scope KdlDocument();
doc.ReadConfig.MetadataMode = .PreserveStyle;
Try!(doc.ReadFile("theme.kdl"));

let theme = doc.Root.Find("theme");
theme.SetArgument(0, .String("midnight"));                            // keeps quotes
theme.Find("accent").SetArgument(0, .Integer(0x7CC4FF, default));     // keeps hex
theme.Find("radius").SetProperty("unit", .String("px"));
theme.AddChild("border").AddArgument(.Integer(1, default));

let output = scope String();
doc.Write(output);
File.WriteAllText("theme.kdl", output);
```

Output:

```kdl
// Studio theme
theme "midnight" {
    accent 0x7CC4FF   // primary highlight
    radius 2 unit=px
    border 1
}
```

Nodes also support `InsertBefore`, `InsertAfter`, `MoveBefore`, `MoveAfter`, `MoveInto`,
`MoveToTopLevel`, `Remove`, `RemoveArgument`, `RemoveProperty`, `SetAnnotation`, and
`RemoveAnnotation`. Call `doc.WriteCanonical(output)` at any time to emit canonical KDL instead.

### Building a document from scratch

```beef
let doc = scope KdlDocument();
let window = doc.AddNode("window");
window.SetProperty("title", .String("Main"));
window.SetProperty("width", .Integer(1280, default), "px");

let save = window.AddChild("button");
save.AddArgument(.String("Save"));
save.SetProperty("on-click", .String("save"));

let output = scope String();
doc.Write(output);
```

Output:

```kdl
window title=Main width=(px)1280 {
    button Save on-click=save
}
```

## Typed mapping (`[KdlObject]`)

`[KdlObject]` generates KDL reading and writing for classes and structs at compile time: no
reflection tables and no runtime registration.

Given `panel.kdl`:

```kdl
title "Inspector"
version 2
panel id=root {
    tags "editor" "dockable"
    button "Save" on-click=save width=120 align=center {
        style color="#5AB4FF" opacity=0.9
    }
    label "Ready"
}
data {
    layout "default"
    theme "dark"
}
```

declare matching Beef types:

```beef
using System;
using System.Collections;
using KdlBeef;

enum Align { Start, Center, End }

[KdlObject]
class Style
{
	public String Color ~ delete _;
	public float Opacity = 1;
}

[KdlObject]
abstract class Widget
{
	public String Id ~ delete _;
}

[KdlObject]
class Button : Widget
{
	[KdlArgument(0)]
	public String Label ~ delete _;

	public String OnClick ~ delete _;
	public int32 Width = 80;
	public Align Align;
	public Style Style ~ delete _;                      // child node: style color=...
}

[KdlObject]
class Label : Widget
{
	[KdlArgument(0)]
	public String Text ~ delete _;
}

[KdlObject]
class Panel : Widget
{
	public List<String> Tags ~ DeleteContainerAndItems!(_);

	[KdlChildren]
	public List<Widget> Items ~ DeleteContainerAndItems!(_);
}

[KdlObject]
class PanelDocument
{
	public String Title ~ delete _;

	[KdlRequired]
	public int32 Version;

	[KdlAlias("main")]
	public Panel Panel ~ delete _;

	public Dictionary<String, String> Data ~ DeleteDictionaryAndKeysAndValues!(_);
}
```

Read, modify, and write back with `KdlSerializer`:

```beef
let model = scope PanelDocument();
Try!(KdlSerializer.ReadFile("panel.kdl", model));
model.Version++;
let button = model.Panel.Items[0] as Button;
if (button != null)
	button.Label.Set("Apply");

let output = scope String();
Try!(KdlSerializer.Write(model, output));               // or KdlSerializer.WriteFile(model, "panel.kdl")
```

Written KDL (`output`):

```kdl
title Inspector
version 3
panel id=root {
    tags editor dockable
    button Apply align=center on-click=save width=120 {
        style color="#5AB4FF" opacity=0.9
    }
    label Ready
}
data {
    layout default
    theme dark
}
```

### Updating a `PreserveStyle` document in place

Instead of rewriting a whole file from scratch, bind a `[KdlObject]` to one node of a
`PreserveStyle` document with `KdlRead` and `KdlWrite`. Given `panel.kdl`:

```kdl
// Main inspector panel
panel id=root {
    // Primary action
    button "Save" on-click=save width=120 align=center
    label "Ready"
}
```

update just the `panel` node in place:

```beef
let doc = scope KdlDocument();
doc.ReadConfig.MetadataMode = .PreserveStyle;
Try!(doc.ReadFile("panel.kdl"));

let panel = scope Panel();
let panelNode = doc.Root.Find("panel");
Try!(panel.KdlRead(panelNode));
let button = panel.Items[0] as Button;
if (button != null)
	button.Label.Set("Apply");
Try!(panel.KdlWrite(panelNode));

let updated = scope String();
doc.Write(updated);
```

Written KDL (`updated`) — comments, quoting, and property order stay intact:

```kdl
// Main inspector panel
panel id=root {
    // Primary action
    button "Apply" on-click=save width=120 align=center
    label "Ready"
}
```

### Custom converters for `(type)` annotations

Implement `IKdlConverter<T>` to handle types the serializer does not know, or values whose
`(type)` annotation carries meaning. Given `metrics.kdl`:

```kdl
padding (px)12
gap (em)1.5
```

register a converter with `[KdlConverter(typeof(Length))]`:

```beef
enum LengthUnit { Px, Em }

struct Length
{
	public double Amount;
	public LengthUnit Unit;
}

[KdlConverter(typeof(Length))]
struct LengthKdl : IKdlConverter<Length>
{
	public static Result<void, KdlParseError> Read(KdlValueRef value, ref Length target)
	{
		if (!value.mValue.TryGetDouble(let amount))
			return .Err(value.MakeError("expected a length such as (px)12"));
		target.Amount = amount;
		if (!value.mHasAnnotation || value.mAnnotation == "px")
			target.Unit = .Px;
		else if (value.mAnnotation == "em")
			target.Unit = .Em;
		else
			return .Err(value.MakeError("expected the unit px or em"));
		return .Ok;
	}

	public static void Write(Length value, KdlValueWriter writer)
	{
		writer.Set(.Float(value.Amount, default), value.Unit == .Px ? "px" : "em");
	}
}

[KdlObject]
class Spacing
{
	public Length Padding;
	public Length Gap;
}

let spacing = scope Spacing();
Try!(KdlSerializer.ReadFile("metrics.kdl", spacing));   // Padding = 12 px, Gap = 1.5 em

let output = scope String();
Try!(KdlSerializer.Write(spacing, output));
```

Written KDL (`output`):

```kdl
padding (px)12.0
gap (em)1.5
```

Type, range, enum, and converter errors point to the exact source location (for example,
`gap (cm)1.5` on line 2):

```
metrics.kdl:2:5: gap: expected the unit px or em
```

### Attributes and lifetimes

Field names, type names, and enum cases map to kebab-case by default (`OnClick` <-> `on-click`).
Supported field types are `bool`, integers, `float`/`double`, `String`, enums, converter types,
nested `[KdlObject]` classes/structs, and `List` / `Dictionary` (with `String`, integer, or enum
keys) nested to any depth.

| Attribute | What it does |
|---|---|
| `[KdlObject(Naming = ..., Name = ...)]` | Generates `IKdlSerializable`; `Naming` is `.KebabCase` (default), `.AsDeclared`, `.SnakeCase`, or `.CamelCase` |
| `[KdlArgument(n)]`, `[KdlArguments]` | Maps a scalar to positional argument `n`, or a `List<T>` to remaining positional arguments |
| `[KdlChild]` | Maps a scalar to a child node holding the value as its argument (`timeout 30`) |
| `[KdlChildren]` | Maps a `List<T>` to all unclaimed child nodes in order, dispatching to `[KdlObject]` subtypes by node name |
| `[KdlName("...")]`, `[KdlAlias("...")]` | Overrides the KDL name; accepts older names on read and renames them in place on write |
| `[KdlRequired]`, `[KdlIgnore]` | Fails the read if missing; skips the field |
| `[KdlConverter(typeof(T))]`, `[KdlUseConverter(typeof(C))]` | Registers a converter globally for `T`, or selects one for a single field |

**Allocators and structs.** `KdlSerializer.Read`, `ReadFile`, and `KdlRead` accept an optional
`ITypedAllocator` (such as `scope BumpAllocator()`): every `String`, child object, and container
created during the read comes from that allocator (types read with an allocator omit `~ delete _`).
`[KdlObject]` structs get a generated `KdlRelease()` method to free any owned fields a read created.

## Compile-time code generation

`KdlDocument` runs inside Beef's `[Comptime]` evaluator, so you can parse and validate `.kdl`
assets during compilation and emit strongly-typed Beef code with `Compiler.EmitTypeBody`. Given
`assets/icons.kdl`:

```kdl
image "Skull" view-box="0 0 64 64" {
    path "M 48 42 L 32 51 Z" fill-rule=even-odd
}
image "Alert" view-box="0 0 40 40" {
    path "M 16 28 L 24 28 Z"
}
```

an `[OnCompile(.TypeInit), Comptime]` method reads the KDL file at compile time, turns syntax or
schema mistakes into build errors with `file:line:column`, and generates typed members on `Icons`:

```beef
using System;
using System.IO;
using KdlBeef;

struct IconPath
{
	public String Data;
	public bool EvenOdd;

	public this(String data, bool evenOdd)
	{
		Data = data;
		EvenOdd = evenOdd;
	}
}

struct IconDef
{
	public String ViewBox;
	public Span<IconPath> Paths;

	public this(String viewBox, Span<IconPath> paths)
	{
		ViewBox = viewBox;
		Paths = paths;
	}
}

static class Icons
{
	[OnCompile(.TypeInit), Comptime]
	static void Generate()
	{
		let path = scope $"{Compiler.ProjectDir}/assets/icons.kdl";
		let text = scope String();
		if (File.ReadAllText(path, text) case .Err)
			Runtime.FatalError(scope $"Icons: cannot read {path}");

		let doc = scope KdlDocument();
		var config = KdlReadConfig() { MetadataMode = .Positions, SourceName = "assets/icons.kdl" };
		if (doc.Read(text, config) case .Err(let error))
			Runtime.FatalError(scope $"{error}");

		let code = scope String();
		for (let image in doc.Nodes.Named("image"))
		{
			StringView name = default;
			if (!image.TryGetString(0, out name))
			{
				if (image.TryGetSourceRange(let range))
					Runtime.FatalError(scope $"{range}: image needs a name");
				Runtime.FatalError("assets/icons.kdl: image needs a name");
			}
			StringView viewBox = image.GetString("view-box", "0 0 64 64");

			code.AppendF("static IconPath[?] s{}Paths = .(", name);
			bool first = true;
			for (let child in image.Children.Named("path"))
			{
				StringView data = default;
				if (!child.TryGetString(0, out data))
				{
					if (child.TryGetSourceRange(let range))
						Runtime.FatalError(scope $"{range}: path needs SVG data");
					continue;
				}
				if (!first)
					code.Append(", ");
				first = false;
				bool evenOdd = child.GetString("fill-rule") == "even-odd";
				code.Append("IconPath(");
				data.QuoteString(code);
				code.Append(evenOdd ? ", true)" : ", false)");
			}
			if (first)
				Runtime.FatalError(scope $"assets/icons.kdl: image \"{name}\" has no paths");
			code.Append(");\n");
			code.AppendF("public static IconDef {} => .(", name);
			viewBox.QuoteString(code);
			code.AppendF(", s{}Paths);\n", name);
		}
		Compiler.EmitTypeBody(typeof(Self), code);
	}
}
```

At runtime there is no KDL parsing at all — `Icons.Skull` and `Icons.Alert` are compiled directly
into the program:

```beef
IconDef icon = Icons.Skull;
Console.WriteLine($"{icon.ViewBox}: {icon.Paths.Length} path(s)");
```

The same pattern works inside a custom `IOnTypeInit` attribute (for example, compiling KDL UI
component definitions into view-builder methods on annotated classes) so invalid files fail the
build instead of failing at runtime.

## Streaming events and resource limits

### Pull reader (`KdlReader`)

`KdlReader` parses KDL in a single pass without building a document, from text in memory or from a
`Stream` with bounded memory. Given `packages.kdl`:

```kdl
package "typescript-linux-x64" version="7.0.2" os=linux cpu=x64
package "typescript-win32-x64" version="7.0.2" os=win32 cpu=x64
```

stream events directly from a `Stream` (or pass a `StringView` to `scope KdlReader(text)`):

```beef
using System;
using System.IO;
using KdlBeef;

Result<void, KdlParseError> ScanPackages(Stream stream, StringView sourceName)
{
	var config = KdlReadConfig() { StreamBufferBytes = 64 * 1024, SourceName = sourceName };
	let reader = scope KdlReader();
	reader.Reset(stream, config);

	while (true)
	{
		switch (Try!(reader.Next()))
		{
		case .StartNode:
			Console.WriteLine($"node: {reader.Name} (depth {reader.Depth})");
		case .Argument:
			if (reader.Value.TryGetString(let name))
				Console.WriteLine($"  arg: {name}");
		case .Property:
			if (reader.Value.TryGetString(let val))
				Console.WriteLine($"  {reader.Name}={val}");
		case .EndNode:
			break;
		case .EndOfDocument:
			return .Ok;
		}
	}
}
```

Event strings (`reader.Name`, `reader.Annotation`, `reader.Value`) are views valid until the next
call to `Next()` or `Reset()`.

### Resource limits (`KdlReadConfig`)

Both `KdlReader` and `KdlDocument` enforce the limits in `KdlReadConfig` and fail with
`KdlErrorKind.ResourceLimitExceeded` when one is exceeded (`0` means unlimited):

```beef
var config = KdlReadConfig()
{
	MaxInputBytes = 4 * 1024 * 1024,
	MaxDepth = 64,
	MaxNodes = 100000,
	MaxStringBytes = 64 * 1024
};
Try!(doc.Read(text, config));
```

| Field | Default | What it limits |
|---|---:|---|
| `MaxDepth` | `256` | Node nesting depth (`1` allows top-level nodes only) |
| `MaxInputBytes` | `0` | Input size in bytes (`ReadFile` checks file size before loading) |
| `MaxNodes` | `0` | Total nodes in the document (slashdashed nodes included) |
| `MaxEntriesPerNode` | `0` | Arguments and properties on a single node |
| `MaxStringBytes` | `0` | Decoded byte length of any name, key, annotation, or string value |
| `MaxRadixDigits` | `4096` | Digits of a hex, octal, or binary integer beyond 64 bits |
| `StreamBufferBytes` | `0` (64 KiB) | Buffer size for `Stream` reads (also makes `ReadFile` stream instead of loading whole) |
| `MaxTokenBytes` | `0` | Streams only: maximum bytes held at once for a single construct |
| `CollectErrors` / `MaxErrors` | `false` / `100` | Continue past syntax errors up to `MaxErrors` |

## Performance

<p align="center"><img src="docs/benchmark.svg" alt="Parsing and writing throughput of KdlBeef compared with other KDL libraries" width="820"></p>

<p align="center"><img src="docs/benchmark-table.svg" alt="Full benchmark results: MB/s for every library on every input, parsing and writing" width="880"></p>

Every library parses the same inputs (four generated, 2–5 MB, and the 16–21 MB HTML-standard
documents from the KDL repository's benchmark) from memory, single-threaded, on Linux x86-64, and writes the
parsed document back to text. Each harness warms up for 1 s, then samples until at least 60% of its
samples are within ±10% of their median; each value is the median of 3 separate processes. Every
harness must report the same node count as ckdl, or its cell is FAIL. Event parsers (ckdl's C core,
zig-kdl) build no document, so they are compared with KdlBeef's `KdlReader` pass rather than its
document. knus reads only KDL v1, so it parses v1 translations of the same inputs. dasel is timed
on its own KDL parser and writer, not on the conversion into its generic data model. Library
versions are pinned. To reproduce, from `bench/compare/`:

```bash
./fetch.sh && ./build.sh && ./gen-inputs.py   # and beefbuild -config=Release at the repository root
./run.sh > results.md && ./plot.py            # table of MB/s, then docs/benchmark*.svg
```

`results.md` has the table and notes on each harness.

### Typed serialization

Every library with a typed mapping reads the 5 MB UI markup into matching native types (windows,
four container kinds, eight widget kinds) and writes them back (`bench/compare/typed.sh`, results
and how faithfully each library maps the document in `bench/compare/typed-results.md`); each checks
the same values after reading and after re-reading its own output:

<p align="center"><img src="docs/benchmark-typed.svg" alt="Typed serialization: ms to read KDL into native types and write them back, KdlBeef against other libraries" width="820"></p>

`[KdlObject]` generates the binding code at compile time and binds from a parsed document, so typed
nodes and hand-edited ones can share a document. It is also the only mapping here that keeps a
container's mixed children in order and the `(px)` annotations; kdl-rs and gokdl2 group children
by kind, and KdlSharp needs the harness to walk the tree.

## Layout

- `src/KdlBeef/` — the library (and `tests/`); `KdlTester/` — the command-line harness
- `docs/architecture.md` — how the reader, document, writer, and `[KdlObject]` work
- `docs/status.md` — current status, verification baseline, and open items
- `docs/spec-reference.md` — KDL 2.0 rules and edge cases
- `docs/implementation-survey.md` — how existing implementations work
- `tests/fetch-spec.sh` — fetches the official spec and test suite
- `bench/compare/` — benchmark of KDL implementations in C, C++, Rust, Go, Java, JavaScript, C#,
  Python and Zig (`results.md`)

## Building

```bash
beefbuild            # library + KdlTester
beefbuild -test      # tests (Debug); -config=TestRelease for Release settings
tests/fetch-spec.sh  # the official test suite, then:
./test-kdl-spec.sh   # the suite in four modes; ./test-roundtrip.sh, ./test-leaks.sh
```

## License

MIT (see `LICENSE`). The KDL specification and test suite are CC BY-SA 4.0 and are fetched, not
included.
