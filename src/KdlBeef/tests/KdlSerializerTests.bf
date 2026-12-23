using System;
using System.Collections;
using KdlBeef;

namespace KdlBeef.Tests;

enum Align
{
	Start,
	Center,
	EndAligned
}

enum LengthUnit
{
	Px,
	Em
}

/// A length with its unit in the annotation: `(px)12`, `(em)2`.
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
class Style
{
	public String Color ~ delete _;
	public float Opacity = 1;
}

[KdlObject]
class Widget
{
	public String Id ~ delete _;
}

[KdlObject]
class Button : Widget
{
	[KdlArgument(0)] public String Label ~ delete _;
	public String OnClick ~ delete _;
	public int32 Width = 80;
	public Length Height;
	public Align Align;
	public bool Enabled = true;
	public Style Style ~ delete _;
}

[KdlObject]
class Label : Widget
{
	[KdlArgument(0)] public String Text ~ delete _;
	[KdlArguments] public List<int32> Numbers ~ delete _;
}

[KdlObject]
class Panel : Widget
{
	public List<String> Tags ~ DeleteContainerAndItems!(_);
	[KdlChildren] public List<Widget> Items ~ DeleteContainerAndItems!(_);
}

/// A property (`label=x`) named as a child item's node (`label "x"`)
[KdlObject]
class Form
{
	public String Label ~ delete _;
	[KdlChildren] public List<Widget> Items ~ DeleteContainerAndItems!(_);
}

[KdlObject]
class TitledForm : Form
{
	public String Title ~ delete _;
}

[KdlObject]
class Measures
{
	public float Ratio;
	public List<float> Ratios ~ delete _;
	public double Wide;
	public List<double> Wides ~ delete _;
	public int32 Size;
	public String Name ~ delete _;
	public String Label ~ delete _;
}

/// A struct that holds a String, freed by the object that has the list
[KdlObject]
struct Person
{
	public String Name;
	public int32 Age;
}

[KdlObject]
class People
{
	public List<Person> List ~ { if (_ != null) { for (let person in _) person.KdlRelease(); delete _; } };
}

/// Structs in every kind of container, and in a struct (one that holds a List of itself)
[KdlObject]
struct Team
{
	public String Title;
	public Person Lead;
	public List<Person> Members;
	public Dictionary<String, Person> ByRole;
	public List<List<Person>> Groups;
	public List<Team> Sub;
	public int32 Size;
}

[KdlObject]
class Teams
{
	public Team Main ~ _.KdlRelease();
	public Dictionary<String, Team> Other ~ { if (_ != null) { for (let entry in _) { delete entry.key; entry.value.KdlRelease(); } delete _; } };
}

[KdlObject]
class Numbers
{
	public List<uint64> Values ~ delete _;
}

[AllowDuplicates]
enum Port { Web = 80, Http = 80, Tls = 443 }

[KdlObject]
class Ports
{
	public Port Port;
	public List<Port> List ~ delete _;
	public Dictionary<Port, Port> Map ~ delete _;
}

[KdlObject]
class Item
{
	[KdlArgument(0)] public String Name ~ delete _;
	public uint64 Big;
}

[KdlObject]
class App
{
	public String Title ~ delete _;
	[KdlRequired] public int32 Version;
	public List<Item> Items ~ DeleteContainerAndItems!(_);
	[KdlAlias("root")] public Panel Main ~ delete _;
	[KdlIgnore] public int Scratch;
}

[KdlObject]
struct Point
{
	[KdlArgument(0)] public int32 X;
	[KdlArgument(1)] public int32 Y;
}

[KdlObject(Naming = .AsDeclared)]
class Shape
{
	public Point Origin;
	public List<Point> Points ~ delete _;
}

[KdlObject]
class Server
{
	public String Host ~ delete _;
	public int32 Port = 80;
}

/// Dictionaries of every supported value kind.
[KdlObject]
class Config
{
	public Dictionary<String, String> Env ~ DeleteDictionaryAndKeysAndValues!(_);
	public Dictionary<String, int32> Limits ~ DeleteDictionaryAndKeys!(_);
	public Dictionary<String, Align> Aligns ~ DeleteDictionaryAndKeys!(_);
	public Dictionary<String, Length> Sizes ~ DeleteDictionaryAndKeys!(_);
	public Dictionary<String, Server> Servers ~ DeleteDictionaryAndKeysAndValues!(_);
	public Dictionary<String, Point> Origins ~ DeleteDictionaryAndKeys!(_);
	public Dictionary<String, List<String>> Groups;
	public Dictionary<String, List<Point>> Paths;

	public ~this()
	{
		if (Groups != null)
		{
			for (let entry in Groups)
			{
				delete entry.key;
				DeleteContainerAndItems!(entry.value);
			}
			delete Groups;
		}
		if (Paths != null)
		{
			for (let entry in Paths)
			{
				delete entry.key;
				delete entry.value;
			}
			delete Paths;
		}
	}
}

/// No destructors: everything a read creates belongs to the allocator it was given.
[KdlObject]
class Arena
{
	public String Name;
	public List<String> Tags;
	public Style Style;
	public Dictionary<String, String> Env;
}

/// [KdlObject] typed mapping: roles, conversions, errors, and in-place updates.
static class KdlSerializerTests
{
	[Test]
	public static void Structs_AsChildrenAndItems()
	{
		let shape = scope Shape();
		Test.Assert(KdlSerializer.Read("Origin 1 2\npoint 3 4\npoint 5 6", shape) case .Ok);
		Test.Assert(shape.Origin.X == 1 && shape.Origin.Y == 2 && shape.Points.Count == 2 && shape.Points[1].Y == 6);
		let text = scope String();
		Test.Assert(KdlSerializer.Write(shape, text) case .Ok);
		Test.Assert(text == "Origin 1 2\npoint 3 4\npoint 5 6\n", text);
	}

	[Test]
	public static void Allocator_OwnsWhatTheReadCreates()
	{
		let arena = scope BumpAllocator();
		let target = scope Arena();
		Test.Assert(KdlSerializer.Read("name \"n\"\ntags \"a\" \"b\"\nstyle color=blue\nenv { A \"1\"; B \"2\"; A \"3\" }", target, .(), arena) case .Ok);
		Test.Assert(target.Name == "n" && target.Tags.Count == 2 && target.Style.Color == "blue");
		Test.Assert(target.Env.Count == 2 && target.Env["A"] == "3");
		// The Style's own `~ delete _` field would free arena memory: detach before the arena goes
		target.Style.Color = null;
	}

	const String cDocument = """
		// An app
		title "My app"
		version 2
		item "a" big=18446744073709551615
		item "b"
		main id=root {
		    tags "x" "y"
		    button "Save" id=save on-click=save width=120 height=(em)2 align=end-aligned enabled=#false {
		        style color=red opacity=0.5
		    }
		    label "Ready" 1 2 3
		    panel id=inner {
		        button "Nested"
		    }
		}

		""";

	[Test]
	public static void Read_EveryRole()
	{
		let app = scope App();
		if (KdlSerializer.Read(cDocument, app) case .Err(let error))
			Test.Assert(false, error.ToString(.. scope .()));
		Test.Assert(app.Title == "My app" && app.Version == 2);
		Test.Assert(app.Items.Count == 2 && app.Items[0].Name == "a" && app.Items[0].Big == uint64.MaxValue && app.Items[1].Big == 0);

		let main = app.Main;
		Test.Assert(main.Id == "root" && main.Tags.Count == 2 && main.Tags[1] == "y");
		Test.Assert(main.Items.Count == 3);
		let button = main.Items[0] as Button;
		Test.Assert(button != null && button.Label == "Save" && button.Id == "save" && button.OnClick == "save");
		Test.Assert(button.Width == 120 && button.Height.Amount == 2 && button.Height.Unit == .Em);
		Test.Assert(button.Align == .EndAligned && !button.Enabled);
		Test.Assert(button.Style.Color == "red" && button.Style.Opacity == 0.5f);
		let label = main.Items[1] as Label;
		Test.Assert(label != null && label.Text == "Ready" && label.Numbers.Count == 3 && label.Numbers[2] == 3);
		let inner = main.Items[2] as Panel;
		Test.Assert(inner != null && inner.Id == "inner" && inner.Items.Count == 1);
		Test.Assert((inner.Items[0] as Button).Label == "Nested" && (inner.Items[0] as Button).Width == 80);
	}

	[Test]
	public static void Write_ThenReadBack()
	{
		let app = scope App();
		app.Title = new .("Out");
		app.Version = 3;
		app.Items = new .();
		app.Items.Add(new Item() { Name = new .("one"), Big = 7 });
		app.Main = new Panel();
		app.Main.Items = new .();
		let button = new Button();
		button.Label = new .("Go");
		button.Height = .() { Amount = 12, Unit = .Px };
		button.Align = .Center;
		app.Main.Items.Add(button);
		let label = new Label();
		label.Text = new .("Hi");
		label.Numbers = new .() { 4, 5 };
		app.Main.Items.Add(label);

		let text = scope String();
		Test.Assert(KdlSerializer.Write(app, text) case .Ok);
		Test.Assert(text.Contains("title Out\nversion 3\nitem one big=7\nmain {\n"), text);
		Test.Assert(text.Contains("button Go align=center enabled=#true height=(px)12.0 width=80"), text);
		Test.Assert(text.Contains("label Hi 4 5"), text);

		let back = scope App();
		Test.Assert(KdlSerializer.Read(text, back) case .Ok);
		Test.Assert(back.Title == "Out" && back.Version == 3 && back.Items[0].Big == 7);
		Test.Assert((back.Main.Items[0] as Button).Height.Amount == 12 && (back.Main.Items[1] as Label).Numbers[1] == 5);
	}

	static void AssertReadError(StringView text, KdlErrorKind kind, StringView message, int line)
	{
		let app = scope App();
		switch (KdlSerializer.Read(text, app))
		{
		case .Ok:
			Test.Assert(false, scope $"`{text}` should fail");
		case .Err(let error):
			let shown = error.ToString(.. scope .());
			Test.Assert(error.mKind == kind && shown.Contains(message) && error.mLine == line, scope $"got `{shown}` ({error.mKind})");
		}
	}

	[Test]
	public static void Errors_AreLocated()
	{
		AssertReadError("title \"x\"", .MissingValue, "The child node `version` is required", 0);
		AssertReadError("version \"two\"", .WrongType, "1:9: version: expected integer, found string", 1);
		AssertReadError("version 2\nmain {\n    button width=99999999999\n}", .InvalidValue, "button: width: 99999999999 is outside the range", 3);
		AssertReadError("version 2\nmain {\n    slider 1\n}", .InvalidValue, "slider: unknown node: expected one of", 3);
		AssertReadError("version 2\nmain {\n    button align=middle\n}", .InvalidValue, "`middle` is not one of start, center, end-aligned", 3);
		AssertReadError("version 2\nmain {\n    button height=(cm)3\n}", .InvalidValue, "expected the unit px or em", 3);
	}

	const String cConfig = """
		env {
		    PATH "/usr/bin"
		    "with space" "x"
		    skipped #null
		}
		limits { cpu 4; memory 512; cpu 8 }
		aligns { title center; body end-aligned }
		sizes { gap (em)2; pad 3 }
		servers {
		    alpha host="a.example" port=8080
		    beta host="b.example"
		}
		origins { home 1 2; away 3 4 }
		groups { ui "button" "label"; empty }
		paths {
		    line { point 0 0; point 5 5 }
		}

		""";

	[Test]
	public static void Dictionaries_Read()
	{
		let config = scope Config();
		if (KdlSerializer.Read(cConfig, config) case .Err(let error))
			Test.Assert(false, error.ToString(.. scope .()));
		// Keys as written; `#null` skipped; the last duplicate wins
		Test.Assert(config.Env.Count == 2 && config.Env["PATH"] == "/usr/bin" && config.Env["with space"] == "x");
		Test.Assert(config.Limits.Count == 2 && config.Limits["cpu"] == 8 && config.Limits["memory"] == 512);
		Test.Assert(config.Aligns["title"] == .Center && config.Aligns["body"] == .EndAligned);
		Test.Assert(config.Sizes["gap"].Unit == .Em && config.Sizes["gap"].Amount == 2 && config.Sizes["pad"].Unit == .Px);
		Test.Assert(config.Servers.Count == 2 && config.Servers["alpha"].Host == "a.example" && config.Servers["alpha"].Port == 8080);
		Test.Assert(config.Servers["beta"].Port == 80);
		Test.Assert(config.Origins["away"].X == 3 && config.Origins["away"].Y == 4);
		Test.Assert(config.Groups["ui"].Count == 2 && config.Groups["ui"][1] == "label" && config.Groups["empty"].Count == 0);
		Test.Assert(config.Paths["line"].Count == 2 && config.Paths["line"][1].X == 5);

		// Reading again replaces the contents (and frees what they owned)
		Test.Assert(KdlSerializer.Read("env { HOME \"/home\" }\nservers { gamma }", config) case .Ok);
		Test.Assert(config.Env.Count == 1 && config.Env["HOME"] == "/home");
		Test.Assert(config.Servers.Count == 1 && config.Servers["gamma"].Host == null);
		Test.Assert(config.Limits.Count == 2);
	}

	[Test]
	public static void Dictionaries_WriteThenReadBack()
	{
		let config = scope Config();
		config.Env = new .();
		config.Env.Add(new .("PATH"), new .("/bin"));
		config.Limits = new .();
		config.Limits.Add(new .("cpu"), 2);
		config.Servers = new .();
		config.Servers.Add(new .("main"), new Server() { Host = new .("h"), Port = 1 });
		config.Groups = new .();
		config.Groups.Add(new .("ui"), new .() { new .("a"), new .("b") });
		config.Paths = new .();
		config.Paths.Add(new .("p"), new .() { .() { X = 1, Y = 2 } });
		config.Sizes = new .();
		config.Sizes.Add(new .("gap"), .() { Amount = 4, Unit = .Em });

		let text = scope String();
		Test.Assert(KdlSerializer.Write(config, text) case .Ok);
		Test.Assert(text.Contains("env {\n    PATH \"/bin\"\n}\n"), text);
		Test.Assert(text.Contains("limits {\n    cpu 2\n}\n") && text.Contains("sizes {\n    gap (em)4.0\n}\n"), text);
		Test.Assert(text.Contains("servers {\n    main host=h port=1\n}\n"), text);
		Test.Assert(text.Contains("groups {\n    ui a b\n}\n") && text.Contains("paths {\n    p {\n        point 1 2\n    }\n}\n"), text);
		Test.Assert(!text.Contains("aligns") && !text.Contains("origins"), text);

		let back = scope Config();
		Test.Assert(KdlSerializer.Read(text, back) case .Ok);
		Test.Assert(back.Env["PATH"] == "/bin" && back.Limits["cpu"] == 2 && back.Servers["main"].Port == 1);
		Test.Assert(back.Groups["ui"][1] == "b" && back.Paths["p"][0].Y == 2 && back.Sizes["gap"].Unit == .Em);
	}

	[Test]
	public static void Dictionaries_UpdateInPlace()
	{
		let doc = scope KdlDocument();
		doc.ReadConfig.MetadataMode = .PreserveStyle;
		Test.Assert(doc.Read("limits {\n    // the CPU cap\n    cpu 0x10\n    old 1\n    memory 512 // MB\n}\n") case .Ok);
		let config = scope Config();
		Test.Assert(config.KdlRead(doc.Root) case .Ok);
		Test.Assert(config.Limits["cpu"] == 16);

		// Kept keys stay in place with their comments and number base; removed keys go; new ones append
		config.Limits["cpu"] = 32;
		if (config.Limits.GetAndRemoveAlt("old") case .Ok(let removed))
			delete removed.key;
		config.Limits.Add(new .("disk"), 100);
		Test.Assert(config.KdlWrite(doc.Root) case .Ok);
		let text = doc.Write(.. scope .());
		Test.Assert(text == "limits {\n    // the CPU cap\n    cpu 0x20\n    memory 512 // MB\n    disk 100\n}\n", text);
	}

	/// A property's key is a child name at the document root only: in a node, children of that name are
	/// [KdlChildren] items.
	[Test]
	public static void Children_NamedAsAProperty()
	{
		StringView input = "label=\"the form\" { label \"first\"; button \"ok\"; }";
		let doc = scope KdlDocument();
		Test.Assert(doc.Read(scope $"form {input}") case .Ok);
		let form = scope Form();
		Test.Assert(form.KdlRead(doc.Nodes.First) case .Ok);
		Test.Assert(form.Label == "the form" && form.Items.Count == 2);
		Test.Assert(((Label)form.Items[0]).Text == "first" && ((Button)form.Items[1]).Label == "ok");
		for (int write < 3)
			Test.Assert(form.KdlWrite(doc.Nodes.First) case .Ok);
		Test.Assert(doc.Nodes.First.Children.Count == 2);
		let again = scope Form();
		Test.Assert(again.KdlRead(doc.Nodes.First) case .Ok);
		Test.Assert(again.Label == "the form" && again.Items.Count == 2);
		// A subclass's property too, for the list in its base
		let titled = scope TitledForm();
		Test.Assert(doc.Read("form title=t { label a; }") case .Ok);
		Test.Assert(titled.KdlRead(doc.Nodes.First) case .Ok);
		Test.Assert(titled.Title == "t" && titled.Items.Count == 1);

		// At the root the property is the child node `label`
		let root = scope Form();
		Test.Assert(KdlSerializer.Read("label \"the form\"\nbutton \"ok\"\n", root) case .Ok);
		Test.Assert(root.Label == "the form" && root.Items.Count == 1);
	}

	/// A null String in a list is left out, as null objects and containers are: `#null` does not read back.
	[Test]
	public static void Lists_NullStrings()
	{
		let panel = scope Panel();
		panel.Tags = new .();
		panel.Tags.Add(new .("a"));
		panel.Tags.Add(null);
		panel.Tags.Add(new .("b"));
		let doc = scope KdlDocument();
		Test.Assert(panel.KdlWrite(doc.Root) case .Ok);
		Test.Assert(doc.Write(.. scope .()).StartsWith("tags a b\n"), doc.Write(.. scope .()));
		let back = scope Panel();
		Test.Assert(back.KdlRead(doc.Root) case .Ok && back.Tags.Count == 2);
	}

	/// Floats round once, from the text; what a field cannot hold is an error; big integers are numbers.
	[Test]
	public static void Numbers_FloatFields()
	{
		let numbers = scope Measures();
		Test.Assert(KdlSerializer.Read("ratio 7.038531e-26\nratios 1_0.5 0x10 #inf\nwide 10000000000000000000\nwides 0x1_0000_0000_0000_0000 -1", numbers) case .Ok);
		Test.Assert(*(uint32*)&numbers.Ratio == 0x15AE43FD);
		Test.Assert(numbers.Ratios[0] == 10.5f && numbers.Ratios[1] == 16 && numbers.Ratios[2].IsInfinity);
		Test.Assert(numbers.Wide == 1e19 && numbers.Wides[0] == 18446744073709551616.0 && numbers.Wides[1] == -1);
		Test.Assert(KdlSerializer.Read("ratio 1e300", numbers) case .Err(let error) && error.mKind == .InvalidValue && error.mLine == 1);
		Test.Assert(KdlSerializer.Read("ratios 1 -1e39", numbers) case .Err(let item) && item.mKind == .InvalidValue);
		Test.Assert(KdlSerializer.Read("wide 1e400", numbers) case .Err(let wide) && wide.mKind == .InvalidValue);
	}

	/// Writing an unchanged object into the document it came from changes nothing, however its values are
	/// written there; a changed float is written in its own shortest digits.
	[Test]
	public static void Update_SameValuesKeepTheirText()
	{
		const String input = "ratio 0.1 // f\nratios 1_0.50 2 1.0e1 0x10 #nan\nwide 10.500\nwides 10 1.50E+3 -0.0\nsize 0x00_FF\nname #\"raw\"#\nlabel \"\\u{41}b\"\n";
		let doc = scope KdlDocument();
		doc.ReadConfig.MetadataMode = .PreserveStyle;
		Test.Assert(doc.Read(input) case .Ok);
		let measures = scope Measures();
		Test.Assert(measures.KdlRead(doc.Root) case .Ok);
		Test.Assert(measures.KdlWrite(doc.Root) case .Ok);
		Test.Assert(doc.Write(.. scope .()) == input, doc.Write(.. scope .()));
		measures.Ratio = 0.3f;
		measures.Ratios[1] = 1e-7f;
		measures.Wides[0] = 11;
		Test.Assert(measures.KdlWrite(doc.Root) case .Ok);
		let changed = doc.Write(.. scope .());
		Test.Assert(changed.StartsWith("ratio 0.3 // f\nratios 1_0.50 1.0E-7 1.0e1 0x10 #nan\nwide 10.500\nwides 11.0 1.50E+3 -0.0\nsize 0x00_FF\n"), changed);
		let back = scope Measures();
		Test.Assert(back.KdlRead(doc.Root) case .Ok && back.Ratio == 0.3f && back.Ratios[1] == 1e-7f);
	}

	/// An enum value that is no case has no name to write.
	[Test]
	public static void Enums_ValueThatIsNoCase()
	{
		let button = scope Button();
		button.Align = (Align)9;
		Test.Assert(button.KdlWrite(scope KdlDocument().Root.AddChild("button")) case .Err(let error) && error.mKind == .InvalidValue && error.mMessage.Contains("align"));
	}

	/// Two cases of one value: both names are read, the first is written.
	[Test]
	public static void Enums_WithRepeatedValues()
	{
		let ports = scope Ports();
		let doc = scope KdlDocument();
		Test.Assert(doc.Read("ports port=http {\n    list http tls\n    map {\n        http http\n    }\n}\n") case .Ok);
		Test.Assert(ports.KdlRead(doc.Nodes.First) case .Ok);
		Test.Assert(ports.Port == .Web && ports.List[0] == .Web && ports.Map[.Http] == .Web);
		let written = scope KdlDocument();
		Test.Assert(ports.KdlWrite(written.Root.AddChild("ports")) case .Ok);
		let output = written.Write(.. scope String());
		Test.Assert(output == "ports port=web {\n    list web tls\n    map {\n        web web\n    }\n}\n", output);
	}

	/// A struct item that fails midway is in the list with what it read, for the list's owner to free
	/// (test-leaks.sh finds it otherwise).
	[Test]
	public static void Lists_StructItemsThatFailMidway()
	{
		let people = scope People();
		Test.Assert(KdlSerializer.Read("person name=\"a name long enough to be on the heap by itself\" age=1\nperson name=\"another name as long as that, or longer\" age=x\n", people) case .Err);
		Test.Assert(people.List.Count == 2 && people.List[0].Age == 1 && people.List[1].Name.StartsWith("another"));
	}

	/// Reading again replaces what structs hold too: nothing of the first read is left behind (test-leaks.sh
	/// finds it otherwise), nor deleted twice.
	[Test]
	public static void Structs_ReadAgain()
	{
		static void Team(String output, StringView name, StringView indent, int depth)
		{
			void Person(StringView node, StringView extra, StringView more)
			{
				output.AppendF("{}{}{} name=\"{} of {}, a name long enough for the heap\" age=3\n", indent, more, node, extra, name);
			}
			output.AppendF("{}title \"the title of {}, long enough for the heap\"\n", indent, name);
			Person("lead", "the lead", "");
			output.AppendF("{}members {{\n", indent);
			Person("person", "one", "\t");
			Person("person", "two", "\t");
			output.AppendF("{0}}}\n{0}by-role {{\n", indent);
			Person("first", "a role", "\t");
			Person("first", "the same role", "\t");
			output.AppendF("{0}}}\n{0}groups {{\n{0}\t- {{\n", indent);
			Person("person", "a member", "\t\t");
			output.AppendF("{0}\t}}\n{0}}}\n", indent);
			if (depth == 0)
				return;
			output.AppendF("{}sub {{\n{}\tteam {{\n", indent, indent);
			Team(output, scope $"{name}'s sub", scope $"{indent}\t\t", depth - 1);
			output.AppendF("{0}\t}}\n{0}}}\n", indent);
		}
		let text = scope String("main {\n");
		Team(text, "main", "\t", 2);
		text.Append("}\nother {\n\ta {\n");
		Team(text, "a", "\t\t", 1);
		text.Append("\t}\n\ta {\n");
		Team(text, "the second a", "\t\t", 1);
		text.Append("\t}\n}\n");
		let teams = scope Teams();
		for (int i < 3)
		{
			let result = KdlSerializer.Read(text, teams);
			if (result case .Err(let error))
				Test.FatalError(scope $"{error}\n{text}");
			Test.Assert(teams.Main.Lead.Name.StartsWith("the lead of main"));
		}
	}

	/// Values beyond int64 are written through a text of their own each: in a loop, not on the stack.
	[Test]
	public static void Lists_ManyUnsignedValues()
	{
		let numbers = scope Numbers();
		numbers.Values = new .();
		for (int i < 300000)
			numbers.Values.Add(uint64.MaxValue - (uint64)i);
		KdlDocument doc = scope .();
		bool ok = false;
		let thread = scope System.Threading.Thread(new [&]() => { ok = numbers.KdlWrite(doc.Root) case .Ok; }, 512 * 1024);
		thread.Start(false);
		thread.Join();
		Test.Assert(ok);
		let back = scope Numbers();
		Test.Assert(back.KdlRead(doc.Root) case .Ok);
		Test.Assert(back.Values.Count == 300000 && back.Values[299999] == uint64.MaxValue - 299999);
	}

	[Test]
	public static void Dictionaries_Errors()
	{
		let config = scope Config();
		let result = KdlSerializer.Read("limits {\n    cpu \"lots\"\n}", config);
		Test.Assert(result case .Err(let error) && error.mKind == .WrongType && error.mLine == 2, "wrong type");
		let missing = KdlSerializer.Read("env {\n    PATH\n}", config);
		Test.Assert(missing case .Err(let error2) && error2.mKind == .MissingValue && error2.mLine == 2, "no value");
	}

	[Test]
	public static void Update_KeepsTheDocumentsStyle()
	{
		let doc = scope KdlDocument();
		doc.ReadConfig.MetadataMode = .PreserveStyle;
		Test.Assert(doc.Read("// config\nversion 1 // bump me\nroot id=old { /* empty */ }\n") case .Ok);
		let app = scope App();
		Test.Assert(app.KdlRead(doc.Root) case .Ok);
		// Read through the alias; written back under the current name, in place
		Test.Assert(app.Main != null && app.Main.Id == "old");
		app.Version = 2;
		app.Main.Id.Set("new");
		Test.Assert(app.KdlWrite(doc.Root) case .Ok);
		let text = doc.Write(.. scope .());
		Test.Assert(text == "// config\nversion 2 // bump me\nmain id=new { /* empty */ }\n", text);
	}
}
