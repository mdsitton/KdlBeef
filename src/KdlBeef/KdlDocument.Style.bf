using System;
using System.Collections;
using FormatCore;
using internal FormatCore;
using internal KdlBeef;

namespace KdlBeef;

[AllowDuplicates]
internal enum KdlStyleFlags : uint16
{
	None = 0,
	/// The pieces were read from the source (a node or entry added in code has none).
	Captured = 1,
	/// The node had a children block in the source (`mBeforeChildren` and `mBlockEnd` are set).
	HasBlock = 2,
	/// Regenerate: the text before the node (it moved), its name, its annotation.
	LeadingDirty = 4,
	NameDirty = 8,
	HeadPrefixDirty = 16,
	/// Regenerate an entry's value, or its key, `=` and annotation.
	ValueDirty = 32,
	PrefixDirty = 64,
	/// The node's tail ends with its terminator (the reader saw a newline, `;` or `//` comment and its
	/// newline); otherwise it was last before a `}` or the end.
	Terminated = 128,
	/// The node's tail ends inside a `//` comment the end of the input closed.
	EndsInComment = 256,
	/// The node's tail ends in a line continuation (`\`) the end of the input closed, which would take a
	/// newline written after it.
	EndsInContinuation = 512
}

/// PreserveStyle: a node's source text, in the order it is written back.
internal struct KdlNodeStyle
{
	/// Before the node: the newline and indentation, comment lines, blank lines, slashdashed nodes.
	public StringView mLeading;
	/// The annotation and the space after it: `(type) `.
	public StringView mHeadPrefix;
	/// The name as written.
	public StringView mName;
	/// From the last entry to just after the children block's `{` (slashdashed blocks included).
	public StringView mBeforeChildren;
	/// From the last child to just after `}`.
	public StringView mBlockEnd;
	/// After the entries (or `}`), through the terminator: a newline, `;` or `//` comment, or nothing
	/// before the parent's `}` or the end.
	public StringView mTail;
	/// How much of mTail is slashdashed entries and blocks (0: none): a children block added in code goes
	/// after them, since no entry may follow a block.
	public int32 mTailSlashdashed;
	public KdlStyleFlags mFlags;
}

/// PreserveStyle: an entry's source text.
internal struct KdlEntryStyle
{
	/// Before the entry: spaces, comments, line continuations, slashdashed entries.
	public StringView mLeading;
	/// The key, `=` and annotation as written, up to the value.
	public StringView mPrefix;
	/// The value as written.
	public StringView mValue;
	public KdlStyleFlags mFlags;
}

/// PreserveStyle: capturing the source text while reading, and writing it back.
extension KdlDocument
{
	/// The node's style record, growing the list to reach it.
	internal ref KdlNodeStyle NodeStyle(uint32 id)
	{
		while (mNodeStyles.Count <= (int)id)
			mNodeStyles.Add(default);
		return ref mNodeStyles[id];
	}

	/// Marks part of a node to be regenerated on write (PreserveStyle documents only).
	internal void MarkNode(uint32 id, KdlStyleFlags flags)
	{
		if (mPreserve && id < (uint32)mNodeStyles.Count)
			mNodeStyles[id].mFlags |= flags;
	}

	/// Marks part of an entry to be regenerated on write (PreserveStyle documents only).
	internal void MarkEntry(int index, KdlStyleFlags flags)
	{
		if (mPreserve && index < mEntryStyles.Count)
			mEntryStyles[index].mFlags |= flags;
	}

	StringView Piece(StringView slice, int sliceStart, int from, int to)
	{
		return mStore.NewText(slice.Substring(from - sliceStart, to - from));
	}

	// Capture (Build calls these for each event)

	void CaptureStartNode(KdlReader reader, uint32 parent, uint32 id, int depth)
	{
		StringView slice = reader.SourceText;
		int start = reader.SourceStart;
		int from = start;
		if (reader.BlockOpenEnd >= 0)
		{
			// The parent's `{` comes with its first child
			ref KdlNodeStyle parentStyle = ref NodeStyle(parent);
			parentStyle.mBeforeChildren = Piece(slice, start, from, reader.BlockOpenEnd);
			parentStyle.mFlags |= .HasBlock;
			from = reader.BlockOpenEnd;
		}
		else if (start == reader.ContentStart)
		{
			from += VersionMarkerLength(slice);
			mVersionMarker = Piece(slice, start, start, from);
		}
		ref KdlNodeStyle style = ref NodeStyle(id);
		style.mLeading = Piece(slice, start, from, reader.Offset);
		style.mHeadPrefix = Piece(slice, start, reader.Offset, reader.NameStart);
		style.mName = Piece(slice, start, reader.NameStart, start + slice.Length);
		style.mFlags |= .Captured;
		// The indentation unit: the first indented line of a nested node
		if (depth == 1 && mIndentUnit.IsEmpty)
		{
			int lineStart = style.mLeading.LastIndexOf('\n') + 1;
			StringView indent = style.mLeading.Substring(lineStart);
			if (!indent.IsEmpty && lineStart > 0 && IsIndentation(indent))
				mIndentUnit.Set(indent);
		}
	}

	static bool IsIndentation(StringView text)
	{
		for (let c in text)
		{
			if (c != ' ' && c != '\t')
				return false;
		}
		return true;
	}

	void CaptureEntry(KdlReader reader, int index)
	{
		StringView slice = reader.SourceText;
		int start = reader.SourceStart;
		while (mEntryStyles.Count <= index)
			mEntryStyles.Add(default);
		ref KdlEntryStyle style = ref mEntryStyles[index];
		style.mLeading = Piece(slice, start, start, reader.Offset);
		style.mPrefix = Piece(slice, start, reader.Offset, reader.ValueStart);
		style.mValue = Piece(slice, start, reader.ValueStart, start + slice.Length);
		style.mFlags = .Captured;
	}

	void CaptureEndNode(KdlReader reader, uint32 id)
	{
		StringView slice = reader.SourceText;
		int start = reader.SourceStart;
		int from = start;
		ref KdlNodeStyle style = ref NodeStyle(id);
		if (reader.BlockOpenEnd >= 0)
		{
			// A block without reported children: its `{` comes with the node's end
			style.mBeforeChildren = Piece(slice, start, from, reader.BlockOpenEnd);
			style.mFlags |= .HasBlock;
			from = reader.BlockOpenEnd;
		}
		if (reader.BlockCloseEnd >= 0)
		{
			style.mBlockEnd = Piece(slice, start, from, reader.BlockCloseEnd);
			style.mFlags |= .HasBlock;
			from = reader.BlockCloseEnd;
		}
		style.mTail = Piece(slice, start, from, start + slice.Length);
		// (The event ends at the last name, value or `}` read, slashdashed or not)
		style.mTailSlashdashed = (int32)Math.Clamp(reader.EndOffset - from, 0, style.mTail.Length);
		if (reader.NodeTerminated)
			style.mFlags |= .Terminated;
		if (reader.NodeEndsInComment)
			style.mFlags |= .EndsInComment;
		if (reader.NodeEndsInContinuation && !reader.NodeTerminated)
			style.mFlags |= .EndsInContinuation;
	}

	void CaptureEnd(KdlReader reader)
	{
		StringView slice = reader.SourceText;
		// (A document without nodes)
		int marker = reader.SourceStart == reader.ContentStart ? VersionMarkerLength(slice) : 0;
		if (marker > 0)
			mVersionMarker = mStore.NewText(slice.Substring(0, marker));
		mTrailing = mStore.NewText(slice.Substring(marker));
		mHasBom = reader.ContentStart == 3;
	}

	/// The length of the version marker, with its newline, that `text` (the start of a document) starts
	/// with, or 0: `/-`, spaces, `kdl-version`, spaces, `1` or `2`, spaces, a newline.
	static int VersionMarkerLength(StringView text)
	{
		char8* p = text.Ptr;
		int n = text.Length;
		if (!text.StartsWith("/-"))
			return 0;
		int i = SkipSpaces(p, 2, n);
		if (!text.Substring(i).StartsWith("kdl-version"))
			return 0;
		int nameEnd = i + "kdl-version".Length;
		i = SkipSpaces(p, nameEnd, n);
		if (i == nameEnd || i == n || (p[i] != '1' && p[i] != '2'))
			return 0;
		i = SkipSpaces(p, i + 1, n);
		int newline = i < n ? KdlChar.NewlineLength(p, i, n) : 0;
		return newline > 0 ? i + newline : 0;
	}

	static int SkipSpaces(char8* text, int from, int end)
	{
		int i = from;
		while (i < end)
		{
			int space = KdlChar.UnicodeSpaceLength(text, i, end);
			if (space == 0)
				break;
			i += space;
		}
		return i;
	}

	// Writing back

	/// Writes the document from its captured source text, regenerating what was added or changed.
	void WritePreserving(String output)
	{
		if (mHasBom)
			output.Append("\u{FEFF}");
		output.Append(mVersionMarker);
		mWriteStart = output.Length;
		mNeedTerminator = false;
		mInComment = false;
		mInContinuation = false;
		uint32 id = mNodes[0].mFirstChild;
		int depth = 0;
		while (id != 0)
		{
			WriteNodeStart(id, depth, output);
			ref KdlNodeRecord node = ref mNodes[id];
			bool hasBlock = node.mFirstChild != 0 || StyleFlags(id).HasFlag(.HasBlock);
			if (hasBlock)
			{
				if (StyleFlags(id).HasFlag(.HasBlock))
					output.Append(mNodeStyles[id].mBeforeChildren);
				else
				{
					// A new block: after the slashdashed entries that ended the node (WriteNodeEnd writes the
					// rest of its tail)
					if (StyleFlags(id).HasFlag(.Captured))
						output.Append(mNodeStyles[id].mTail.Substring(0, mNodeStyles[id].mTailSlashdashed));
					output.Append(" {");
				}
				if (node.mFirstChild != 0)
				{
					id = node.mFirstChild;
					depth++;
					continue;
				}
				WriteNodeEnd(id, depth, true, output);
			}
			else
				WriteNodeEnd(id, depth, false, output);
			// Next: the sibling, or the sibling of the nearest ancestor that has one, closing blocks
			while (true)
			{
				if (mNodes[id].mNextSibling != 0)
				{
					id = mNodes[id].mNextSibling;
					break;
				}
				id = mNodes[id].mParent;
				if (id == 0)
					break;
				depth--;
				WriteNodeEnd(id, depth, true, output);
			}
		}
		// (The last node read ended with a terminator if anything follows it: one moved here may not have)
		if (!mTrailing.IsEmpty)
			TerminateNode(output);
		output.Append(mTrailing);
	}

	/// Ends the node written last, when it was kept from a place where nothing followed it, before
	/// something that would otherwise read as more of it (a node, slashdashed or not): `a` then `b` as
	/// `ab`, or `b` as an argument of `a`.
	void TerminateNode(String output)
	{
		if (!mNeedTerminator)
			return;
		output.Append('\n');
		// (The first newline belonged to the line continuation)
		if (mInContinuation)
			output.Append('\n');
		mNeedTerminator = false;
		mInComment = false;
		mInContinuation = false;
	}

	/// Whether a block's end (from its last child to its `}`) starts with something other than the `}` or
	/// a newline, which end the last child: a slashdashed node or a comment.
	static bool NeedsTerminatorBefore(StringView blockEnd)
	{
		for (let c in blockEnd.RawChars)
		{
			if (c != ' ' && c != '\t')
				return c != '}' && c != '\n' && c != '\r';
		}
		return false;
	}

	KdlStyleFlags StyleFlags(uint32 id)
	{
		return id < (uint32)mNodeStyles.Count ? mNodeStyles[id].mFlags : .None;
	}

	/// The node's leading text, annotation, name and entries.
	void WriteNodeStart(uint32 id, int depth, String output)
	{
		ref KdlNodeRecord node = ref mNodes[id];
		KdlNodeStyle style = id < (uint32)mNodeStyles.Count ? mNodeStyles[id] : default;
		bool captured = style.mFlags.HasFlag(.Captured);
		TerminateNode(output);
		if (captured && !style.mFlags.HasFlag(.LeadingDirty))
			output.Append(style.mLeading);
		else
		{
			// On a line of its own, indented like the document
			if (output.Length > mWriteStart && !output.EndsWith('\n'))
				output.Append('\n');
			AppendIndent(output, depth);
		}
		if (captured && !style.mFlags.HasFlag(.HeadPrefixDirty))
			output.Append(style.mHeadPrefix);
		else if (node.mFlags.HasFlag(.HasAnnotation))
			KdlCanonical.AppendAnnotation(output, node.mAnnotation);
		if (captured && !style.mFlags.HasFlag(.NameDirty))
			output.Append(style.mName);
		else
			KdlCanonical.AppendString(output, node.mName);

		for (int32 i = node.mEntryStart; i < node.mEntryStart + node.mEntryCount; i++)
		{
			ref KdlEntryRecord entry = ref mEntries[i];
			KdlEntryStyle entryStyle = i < mEntryStyles.Count ? mEntryStyles[i] : default;
			bool entryCaptured = entryStyle.mFlags.HasFlag(.Captured);
			output.Append(entryCaptured ? entryStyle.mLeading : " ");
			if (entryCaptured && !entryStyle.mFlags.HasFlag(.PrefixDirty))
				output.Append(entryStyle.mPrefix);
			else
			{
				if (entry.mFlags.HasFlag(.IsProperty))
				{
					KdlCanonical.AppendString(output, entry.mKey);
					output.Append('=');
				}
				if (entry.mFlags.HasFlag(.HasAnnotation))
					KdlCanonical.AppendAnnotation(output, entry.mAnnotation);
			}
			if (entryCaptured && !entryStyle.mFlags.HasFlag(.ValueDirty))
				output.Append(entryStyle.mValue);
			else
				AppendStyledValue(output, entry.mValue, entryCaptured ? entryStyle.mValue : default);
		}
	}

	/// The end of a node: its block's end (when `hasBlock`) and its tail.
	void WriteNodeEnd(uint32 id, int depth, bool hasBlock, String output)
	{
		KdlNodeStyle style = id < (uint32)mNodeStyles.Count ? mNodeStyles[id] : default;
		if (hasBlock)
		{
			if (style.mFlags.HasFlag(.HasBlock))
			{
				// The last child's tail may end in a `//` comment or a line continuation the end of the input
				// closed (it moved here from the end): the `}` would be inside it
				if (NeedsTerminatorBefore(style.mBlockEnd))
					TerminateNode(output);
				else if (mInComment || mInContinuation)
					output.Append('\n');
				output.Append(style.mBlockEnd);
			}
			else
			{
				if (!output.EndsWith('\n'))
					output.Append('\n');
				AppendIndent(output, depth);
				output.Append('}');
			}
		}
		if (style.mFlags.HasFlag(.Captured))
		{
			// How the node ended in the source, as the reader saw it: what follows may need a terminator.
			// (A new block's slashdashed part was written before it)
			output.Append(hasBlock && !style.mFlags.HasFlag(.HasBlock) ? style.mTail.Substring(style.mTailSlashdashed) : style.mTail);
			mNeedTerminator = !style.mFlags.HasFlag(.Terminated);
			mInComment = style.mFlags.HasFlag(.EndsInComment);
			mInContinuation = style.mFlags.HasFlag(.EndsInContinuation);
		}
		else
		{
			output.Append('\n');
			mNeedTerminator = false;
			mInComment = false;
			mInContinuation = false;
		}
	}

	void AppendIndent(String output, int depth)
	{
		StringView unit = mIndentUnit.IsEmpty ? "    " : mIndentUnit;
		for (int i < depth)
			output.Append(unit);
	}

	/// Writes a changed or added value, in the form its original had when there is one: the same
	/// radix (and hex case) for integers; quoted, raw or bare for strings.
	static void AppendStyledValue(String output, KdlValue value, StringView original)
	{
		switch (value)
		{
		case .Integer(let v, ?):
			StringView digits = original;
			if (digits.StartsWith('-') || digits.StartsWith('+'))
				digits = digits.Substring(1);
			uint32 radix = digits.StartsWith("0x") ? 16 : digits.StartsWith("0o") ? 8 : digits.StartsWith("0b") ? 2 : 10;
			if (radix == 10)
			{
				v.ToString(output);
				return;
			}
			bool upper = false;
			for (let c in digits.Substring(2))
			{
				if (c >= 'A' && c <= 'F')
					upper = true;
			}
			AppendRadix(output, v, radix, upper);
		case .String(let s):
			if (original.StartsWith('"'))
				KdlCanonical.AppendQuoted(output, s);
			else if (original.StartsWith('#') && CanWriteRaw(s))
				AppendRaw(output, s);
			else
				KdlCanonical.AppendString(output, s);
		default:
			KdlCanonical.AppendValue(output, value);
		}
	}

	static void AppendRadix(String output, int64 value, uint32 radix, bool upper)
	{
		uint64 magnitude = value < 0 ? (uint64)0 &- (uint64)value : (uint64)value;
		if (value < 0)
			output.Append('-');
		output.Append(radix == 16 ? "0x" : radix == 8 ? "0o" : "0b");
		char8[64] digits = ?;
		int count = 0;
		repeat
		{
			uint32 digit = (uint32)(magnitude % radix);
			digits[count++] = digit < 10 ? (char8)('0' + digit) : (char8)((upper ? 'A' : 'a') + digit - 10);
			magnitude /= radix;
		}
		while (magnitude != 0);
		while (count > 0)
			output.Append(digits[--count]);
	}

	/// Whether a raw string can hold `s`: one line of UTF-8, no code point that must be escaped, and not starting
	/// with two quotes (or being one), which would open it as `#"""`, a multi-line raw string.
	static bool CanWriteRaw(StringView s)
	{
		if (s.StartsWith('"') && (s.Length == 1 || s[1] == '"'))
			return false;
		int i = 0;
		while (i < s.Length)
		{
			int length = (uint8)s[i] < 0x80 ? 1 : Utf8.ValidSequenceLength(s.Ptr, i, s.Length);
			if (length == 0)
				return false;
			char32 cp = Utf8.Decode(s.Ptr, i, ?);
			if (KdlChar.IsNewline(cp) || KdlChar.IsDisallowed(cp))
				return false;
			i += length;
		}
		return true;
	}

	/// `#"…"#` with enough `#`s that no `"` followed by them occurs inside.
	static void AppendRaw(String output, StringView s)
	{
		int hashes = 1;
		for (int i < s.Length)
		{
			if (s[i] != '"')
				continue;
			int run = 0;
			while (i + 1 + run < s.Length && s[i + 1 + run] == '#')
				run++;
			hashes = Math.Max(hashes, run + 1);
		}
		output.Append('#', hashes);
		output.Append('"');
		output.Append(s);
		output.Append('"');
		output.Append('#', hashes);
	}
}
