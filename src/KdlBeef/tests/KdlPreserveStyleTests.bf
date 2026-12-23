using System;
using KdlBeef;

namespace KdlBeef;

/// KdlMetadataMode.PreserveStyle: documents written back as they were read, edits regenerating only
/// what changed.
static class KdlPreserveStyleTests
{
	static KdlDocument ReadPreserving(KdlDocument doc, StringView input)
	{
		doc.ReadConfig.MetadataMode = .PreserveStyle;
		if (doc.Read(input) case .Err(let error))
			Test.Assert(false, scope $"`{input}` failed: {error}");
		return doc;
	}

	static void AssertWrites(KdlDocument doc, StringView expected)
	{
		let output = doc.Write(.. scope .());
		Test.Assert(output == expected, scope $"got:\n{output}\nexpected:\n{expected}");
	}

	/// The README's example, from text instead of a file.
	[Test]
	public static void Readme_Example()
	{
		let doc = scope KdlDocument();
		doc.ReadConfig.MetadataMode = .PreserveStyle;
		if (doc.Read("// UI\nbutton \"Save\" on-click=save\nlabel \"Ready\"\n") case .Err(let error))
			Test.Assert(false, error.ToString(.. scope .()));
		int handlers = 0;
		for (let node in doc.Nodes)
		{
			if (node.Name == "button" && node.TryGetString("on-click", let handler))
				handlers += handler == "save" ? 1 : 0;
			node.SetProperty("enabled", .Bool(true));
		}
		Test.Assert(handlers == 1);
		let text = doc.Write(.. scope .());
		Test.Assert(text == "// UI\nbutton \"Save\" on-click=save enabled=#true\nlabel \"Ready\" enabled=#true\n", text);

		let reader = scope KdlReader(text);
		int events = 0;
		while (reader.Next() case .Ok(let event) && event != .EndOfDocument)
			events++;
		Test.Assert(events == 9);
	}

	[Test]
	public static void Unchanged_WritesTheInputBack()
	{
		let input = scope String("\u{FEFF}// Settings\r\n\r\n");
		input.Append("window   title=\"Main\"  /* size */ width=(px)0x500 {\n");
		input.Append("\tpanel; spacer 1_000 \\\n\t\tlast=#true\n");
		input.Append("\t/- hidden { a }\n");
		input.Append("\tlabel #\"C:\\path\"# \"\"\"\n\t\tmulti\n\t\t\"\"\" ; tail { x }\n");
		input.Append("}   // end\n\n// trailing comment");
		let doc = ReadPreserving(scope KdlDocument(), input);
		AssertWrites(doc, input);
		// The canonical form is still there
		Test.Assert(doc.WriteCanonical(.. scope .()).StartsWith("window title=Main width=(px)1280 {\n    panel\n"));
	}

	[Test]
	public static void Values_KeepTheirForm()
	{
		let doc = ReadPreserving(scope KdlDocument(), "n color=0xFF00FF mask=0b1010 id=save label=\"Save\" path=#\"C:\\x\"# 1.5 // brand\n");
		let n = doc.Nodes.First;
		n.SetProperty("color", .Integer(0xABC, default));
		n.SetProperty("mask", .Integer(5, default));
		n.SetProperty("id", .String("load"));
		n.SetProperty("label", .String("Cancel"));
		n.SetProperty("path", .String("C:\\\"y\"#"));
		n.SetArgument(0, .Float(2.5, default));
		AssertWrites(doc, "n color=0xABC mask=0b101 id=load label=\"Cancel\" path=##\"C:\\\"y\"#\"## 2.5 // brand\n");

		// A bare string that can no longer be bare is quoted
		n.SetProperty("id", .String("two words"));
		Test.Assert(doc.Write(.. scope .()).Contains("id=\"two words\""));
	}

	[Test]
	public static void Additions_FitTheDocument()
	{
		let doc = ReadPreserving(scope KdlDocument(), "button \"OK\" // primary\npanel // main\n");
		doc.Nodes.First.SetProperty("enabled", .Bool(true));
		doc.Nodes.Last.AddChild("child").AddArgument(.Integer(1, default));
		AssertWrites(doc, "button \"OK\" enabled=#true // primary\npanel {\n    child 1\n} // main\n");

		// Indentation follows the document's (tabs here)
		ReadPreserving(doc, "a {\n\tb\n}\n");
		doc.Nodes.First.AddChild("c");
		doc.AddNode("d");
		AssertWrites(doc, "a {\n\tb\n\tc\n}\nd\n");

		// A node after one that ends the input without a newline starts a line of its own
		ReadPreserving(doc, "a 1");
		doc.AddNode("b");
		AssertWrites(doc, "a 1\nb\n");
	}

	/// What the document writes reads back as the document (compared in the canonical form).
	static void AssertWritesItself(KdlDocument doc, StringView input)
	{
		let output = doc.Write(.. scope .());
		let again = scope KdlDocument();
		if (again.Read(output) case .Err(let error))
			Test.FatalError(scope $"`{input}` edited to `{output}`: {error}");
		let expected = doc.WriteCanonical(.. scope .());
		let actual = again.WriteCanonical(.. scope .());
		Test.Assert(actual == expected, scope $"`{input}` edited to `{output}`:\nexpected {expected}\nread {actual}");
	}

	/// A node that ended at its parent's `}` (or the end) moved to where slashdashed text follows: that
	/// text stays its own, not the node's arguments.
	[Test]
	public static void Moves_BeforeSlashdashedText()
	{
		let doc = ReadPreserving(scope KdlDocument(), "p{q}\n/-z 1 2");
		doc.Nodes.First.Children.First.MoveAfter(doc.Nodes.First);
		AssertWrites(doc, "p{}\nq\n/-z 1 2");

		ReadPreserving(doc, "p { a; /- b 2 3\n}\nq { z }");
		doc.Nodes.Last.Children.First.MoveInto(doc.Nodes.First);
		AssertWritesItself(doc, "p { a; /- b 2 3\n}\nq { z }");
		Test.Assert(doc.Write(.. scope .()).Contains("/- b 2 3"));

		// Nothing is added where nothing follows
		ReadPreserving(doc, "p { a }; q { z }");
		doc.Nodes.Last.Children.First.MoveInto(doc.Nodes.First);
		AssertWritesItself(doc, "p { a }; q { z }");
	}

	/// A block added to a node goes after its slashdashed entries (none may follow a block) and before
	/// the rest of its line.
	[Test]
	public static void Additions_BlockAfterSlashdashedEntries()
	{
		let doc = ReadPreserving(scope KdlDocument(), "button \"x\" /-disabled=#true /* c */ // d\n");
		doc.Nodes.First.AddChild("icon");
		AssertWrites(doc, "button \"x\" /-disabled=#true {\n    icon\n} /* c */ // d\n");
		ReadPreserving(doc, "n /-{ old } /-{ older; }; m");
		doc.Nodes.First.AddChild("new");
		AssertWrites(doc, "n /-{ old } /-{ older; } {\n    new\n}; m");
		ReadPreserving(doc, "n /-\"\"\"\n  a } b\n  \"\"\" \\\n  /-k=(t)#\"// \"#");
		doc.Nodes.First.AddChild("c");
		AssertWrites(doc, "n /-\"\"\"\n  a } b\n  \"\"\" \\\n  /-k=(t)#\"// \"# {\n    c\n}");
	}

	/// A line continuation the end of the input closed takes the next newline: a node after it needs
	/// another, a `}` one.
	[Test]
	public static void Moves_FromALineContinuationAtTheEnd()
	{
		for (let input in StringView[]("a 1\nb \\", "a 1\nb \\ // c", "a 1\nb 2 \\  ", "a 1\nb k=2 \\ /* c */"))
		{
			let doc = ReadPreserving(scope KdlDocument(), input);
			AssertWrites(doc, input);
			doc.Nodes.Last.MoveBefore(doc.Nodes.First);
			AssertWritesItself(doc, input);
			ReadPreserving(doc, input);
			doc.Nodes.Last.MoveInto(doc.Nodes.First);
			AssertWritesItself(doc, input);
			ReadPreserving(doc, input);
			doc.AddNode("new");
			AssertWritesItself(doc, input);
			let braces = scope String("p { a }\n")..Append(input);
			ReadPreserving(doc, braces);
			doc.Nodes.Last.MoveInto(doc.Nodes.First);
			AssertWritesItself(doc, braces);
		}
	}

	/// Random moves, removals and additions in documents with comments, slashdashes and line
	/// continuations at every boundary.
	[Test]
	public static void Edits_Random()
	{
		StringView[?] starts = .("", "\n", "  ", "// c\n", "/* c */ ", "/-s 1\n", "/- s { t; }\n    ");
		StringView[?] entries = .("", " 1", " k=2", " /-3", " /-k=4 5", " \\\n 6", " \"\"\"\n  m\n  \"\"\"");
		StringView[?] blocks = .("", "", " /-{ x }", " { a }", " {a;b 1}", " {\n    a // c\n    /-b 2\n    }", " { a /-1 } /-{ y 1 }", " { /-z 1\n }");
		StringView[?] ends = .("\n", ";", " // e\n", " ; ", "\r\n", " /-7\n", " \\\n\n");
		StringView[?] lasts = .("", "\n", " // e", " \\", " \\ // e", " /-8", "\n/-z 1 2", "\n// end\n");
		let random = scope Random(4242);
		let input = scope String();
		let doc = scope KdlDocument();
		for (int round < 4000)
		{
			input.Clear();
			int count = 1 + random.Next(4);
			for (int i < count)
			{
				input.Append(starts[random.Next(starts.Count)]);
				input.AppendF("n{}", i);
				input.Append(entries[random.Next(entries.Count)]);
				let block = blocks[random.Next(blocks.Count)];
				input.Append(block);
				let end = i < count - 1 ? ends[random.Next(ends.Count)] : lasts[random.Next(lasts.Count)];
				// (A slashdashed entry may not follow a block)
				input.Append(block.IsEmpty || !(end.Contains("/-7") || end.Contains("/-8")) ? end : "\n");
			}
			ReadPreserving(doc, input);
			AssertWrites(doc, input);
			for (int edit < 1 + random.Next(4))
			{
				let nodes = scope System.Collections.List<KdlNode>();
				for (let node in doc.Root.Descendants)
					nodes.Add(node);
				if (nodes.IsEmpty)
				{
					doc.AddNode("first");
					continue;
				}
				let node = nodes[random.Next(nodes.Count)];
				let other = nodes[random.Next(nodes.Count)];
				switch (random.Next(7))
				{
				case 0: node.Remove();
				case 1: node.MoveBefore(other);
				case 2: node.MoveAfter(other);
				case 3: node.MoveInto(other);
				case 4: node.AddChild("child").AddArgument(.Bool(true));
				case 5: node.AddArgument(.Integer(9, default));
				default: doc.AddNode("added");
				}
			}
			AssertWritesItself(doc, input);
		}
	}

	/// The version marker stays the document's first line, whatever happens to the first node.
	[Test]
	public static void VersionMarker_StaysFirst()
	{
		let doc = ReadPreserving(scope KdlDocument(), "\u{FEFF}/- kdl-version 2 \r\n// about a\na\nb\n");
		AssertWrites(doc, "\u{FEFF}/- kdl-version 2 \r\n// about a\na\nb\n");
		doc.Nodes.First.InsertBefore("z");
		AssertWrites(doc, "\u{FEFF}/- kdl-version 2 \r\nz\n// about a\na\nb\n");
		doc.Nodes.Find("a").Remove();
		doc.Nodes.Find("z").Remove();
		AssertWrites(doc, "\u{FEFF}/- kdl-version 2 \r\nb\n");
		doc.Nodes.First.Remove();
		AssertWrites(doc, "\u{FEFF}/- kdl-version 2 \r\n");

		// Without a node, and with one added
		ReadPreserving(doc, "/-kdl-version 1\n// nothing yet\n");
		AssertWrites(doc, "/-kdl-version 1\n// nothing yet\n");
		doc.AddNode("n");
		AssertWrites(doc, "/-kdl-version 1\nn\n// nothing yet\n");

		// Slashdashed nodes that are no marker belong to the node after them
		for (let other in StringView[]("/- kdl-version 3\n", "/- kdl-version 2 x\n", "/- kdl-versions 2\n", "/-kdl-version2\n", "\n/- kdl-version 2\n"))
		{
			ReadPreserving(doc, scope $"{other}a\nb\n");
			AssertWrites(doc, scope $"{other}a\nb\n");
			doc.Nodes.First.Remove();
			AssertWrites(doc, "b\n");
		}
	}

	/// Text set in code that is not UTF-8 is written with U+FFFD for the bytes at fault, so the document
	/// reads back.
	[Test]
	public static void Changes_TextThatIsNotUtf8()
	{
		for (int cut in 1 ... 3)
		{
			// A sequence cut short at the end of the text, in memory where more bytes follow
			let bytes = scope String("x\u{1F600}yz");
			StringView broken = .(bytes, 0, 1 + cut);
			String expected = scope .("x")..PadRight(1 + cut, '?');
			expected.Replace("?", "\u{FFFD}");
			for (let input in StringView[]("n a k=v\n", "n \"a\" k=#\"v\"#\n"))
			{
				let doc = ReadPreserving(scope KdlDocument(), input);
				let node = doc.Nodes.First;
				node.Name = broken;
				node.SetArgument(0, .String(broken));
				node.SetProperty("k", .String(broken));
				node.SetProperty(broken, .String(broken));
				node.SetAnnotation(broken);
				for (bool canonical in bool[](false, true))
				{
					let output = scope String();
					if (canonical)
						doc.WriteCanonical(output);
					else
						doc.Write(output);
					let again = ReadPreserving(scope KdlDocument(), output);
					let read = again.Nodes.First;
					Test.Assert(read.Name == expected && read.Annotation == expected, output);
					Test.Assert(read.GetString("k") == expected && read.GetString(expected) == expected && read.GetString(0) == expected, output);
				}
			}
		}
	}

	[Test]
	public static void Changes_NamesAnnotationsRemovalsMoves()
	{
		let doc = ReadPreserving(scope KdlDocument(), "(old)node 1\n");
		let node = doc.Nodes.First;
		node.Name = "renamed";
		AssertWrites(doc, "(old)renamed 1\n");
		node.SetAnnotation("new");
		AssertWrites(doc, "(new)renamed 1\n");

		// A removed node takes the comments before it along
		ReadPreserving(doc, "a\n// about b\nb 2\nc\n");
		doc.Nodes.Find("b").Remove();
		AssertWrites(doc, "a\nc\n");

		ReadPreserving(doc, "x {\n    y\n}\nz 1\n");
		doc.Nodes.Last.MoveInto(doc.Nodes.First);
		AssertWrites(doc, "x {\n    y\n    z 1\n}\n");

		// Removing an entry removes the space before it
		ReadPreserving(doc, "n a b=1 c\n");
		doc.Nodes.First.RemoveProperty("b");
		AssertWrites(doc, "n a c\n");
	}
}
