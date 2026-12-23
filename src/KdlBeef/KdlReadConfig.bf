using System;

namespace KdlBeef;

/// @brief What a KdlDocument records about the source while reading.
public enum KdlMetadataMode : uint8
{
	/// @brief Nothing beyond the content.
	None,
	/// @brief Where each node and entry came from (`KdlNode.TryGetSourceRange`,
	/// `KdlEntry.TryGetSourceRange`), for diagnostics such as "button at main.kdl:12:5". The document
	/// is still written in canonical form.
	Positions,
	/// @brief Positions, plus the source text around and of every node and entry (comments, blank
	/// lines, indentation, slashdashed content, how names and values were written), so `Write`
	/// reproduces the document as it was read, regenerating only what was changed.
	PreserveStyle
}

/// Settings for reading KDL: metadata, the source name for errors, and resource limits for untrusted
/// input. Used by KdlReader (limits and source name) and KdlDocument (all of it).
public struct KdlReadConfig
{
	/// @brief What the document records about the source (KdlDocument only).
	public KdlMetadataMode MetadataMode = .None;
	/// @brief Name of the input for error messages and source ranges, typically its file path
	/// (ReadFile uses the path when this is empty). Only read during the call; copies are kept.
	public StringView SourceName = default;

	/// @brief Report every error instead of stopping at the first (for hot reload): after a syntax
	/// error the reader skips the rest of the broken node (to its newline or `;`, over strings,
	/// comments and children blocks) and goes on. KdlReader.Next returns each error and continues on
	/// the next call; a KdlDocument keeps what it could read and lists the errors in `Errors`.
	/// Encoding, I/O and resource-limit errors still stop the read.
	public bool CollectErrors = false;
	/// @brief With CollectErrors: stop after this many errors. 0 = unlimited.
	public int MaxErrors = 100;

	/// @brief Maximum node nesting depth: 1 allows top-level nodes only. 0 = unlimited.
	public int MaxDepth = 256;
	/// @brief Maximum input size in bytes. 0 = unlimited.
	public int MaxInputBytes = 0;
	/// @brief Maximum number of nodes in the document, slashdashed ones included. 0 = unlimited.
	public int MaxNodes = 0;
	/// @brief Maximum number of arguments and properties on one node, slashdashed ones included.
	/// 0 = unlimited.
	public int MaxEntriesPerNode = 0;
	/// @brief Maximum length in bytes of any string (a name, key, annotation or value, after
	/// unescaping). 0 = unlimited.
	public int MaxStringBytes = 0;
	/// @brief Maximum number of digits, underscores included, of a hexadecimal, octal or binary integer
	/// beyond 64 bits. The canonical form has it in decimal, which takes time quadratic in its length: half
	/// a millisecond at the default, 10 seconds for 640,000 digits. 0 = unlimited.
	public int MaxRadixDigits = 4096;

	/// @brief Buffer size in bytes for reading a Stream. 0 = default (64 KiB); values below 16 are
	/// raised to 16. Setting it also makes KdlDocument.ReadFile stream the file through a buffer of
	/// this size instead of loading it whole.
	public int StreamBufferBytes = 0;
	/// @brief Streams only: the most bytes the reader may hold at once for one construct (a node's head
	/// or an entry, with any comments inside it; a string of any length), counted from the construct's
	/// start through what the reader looks at to find its end (a few bytes of lookahead, at most one
	/// code point, past the last byte). Longer constructs fail with ResourceLimitExceeded whatever the
	/// buffer size: the buffer never grows past this, and StreamBufferBytes is lowered to it. Whitespace
	/// and comments between nodes are not held. With PreserveStyle, the source text kept for the next
	/// node (the comments and blank lines before it) counts too. 0 = unlimited (bounded only by
	/// MaxInputBytes and MaxStringBytes).
	public int MaxTokenBytes = 0;
}
