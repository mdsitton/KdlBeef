using System;
using FormatCore;
using internal FormatCore;
using internal KdlBeef;

namespace KdlBeef;

/// KDL's character rules for FormatCore's generic UTF-8 validator, line counter and cursors: the code
/// points that may not appear literally (control characters other than the whitespace and newlines,
/// DEL, the bidi controls, U+FEFF after the start) and KDL's newlines (CR, LF, CRLF, NEL, VT, FF, LS,
/// PS). Every member is static and inlined into the generic code that uses it.
internal struct KdlText : ITextPolicy
{
	public static bool ValidatesUpFront
	{
		[Inline]
		get => true;
	}

	/// ASCII other than DEL and the control characters, tab, LF and CR excepted (the bytes of indented
	/// text). Exact per byte: once the high bits are known to be clear, adding to a byte cannot carry
	/// into the next one. (VT and FF are allowed too, but rare: they take the byte checks.)
	[Inline]
	public static bool IsPlainWord(uint64 word)
	{
		// Reject any byte >= 0x80 or == 0x7F (for bytes < 0x80, byte + 1 sets bit 7 iff byte == 0x7F;
		// bytes >= 0x80 already set bit 7 in word, so wrapping addition cannot hide them).
		if (((word | (word &+ Swar.Ones)) & Swar.High) != 0)
			return false;
		// High bit set for bytes >= 0x20
		uint64 printable = (word + 0x60 * Swar.Ones) & Swar.High;
		if (printable == Swar.High)
			return true;
		uint64 control = ~printable & Swar.High;
		uint64 allowed = Swar.BytesEqual(word, 0x09) | Swar.BytesEqual(word, 0x0A) | Swar.BytesEqual(word, 0x0D);
		return (control & ~allowed) == 0;
	}

	/// 32 bytes at once: all ASCII other than DEL, then all printable (0x20-0x7E); only a block with a
	/// control character checks which (indented KDL holds a newline every few dozen bytes). Implemented
	/// explicitly rather than relying on ITextPolicy's default method: Beef's comptime VM aborts with
	/// "OOB method reference" when resolving an inherited default interface method lazily.
	[Inline]
	public static bool IsPlainBlock(uint64 a, uint64 b, uint64 c, uint64 d)
	{
		const uint64 add = 0x6060606060606060UL;
		if (((a | b | c | d | (a &+ Swar.Ones) | (b &+ Swar.Ones) | (c &+ Swar.Ones) | (d &+ Swar.Ones)) & Swar.High) != 0)
			return false;
		if (((a + add) & (b + add) & (c + add) & (d + add) & Swar.High) == Swar.High)
			return true;
		return (BadControls(a) | BadControls(b) | BadControls(c) | BadControls(d)) == 0;
	}

	/// The high bit of each byte of an ASCII word that is a control character other than tab, LF and CR.
	[Inline]
	static uint64 BadControls(uint64 word)
	{
		return Swar.BytesBelowSpace(word) & ~(Swar.BytesEqual(word, 0x09) | Swar.BytesEqual(word, 0x0A) | Swar.BytesEqual(word, 0x0D));
	}

	[Inline]
	public static bool AllowsAscii(uint8 b) => !(b <= 0x08 || (b >= 0x0E && b <= 0x1F) || b == 0x7F);

	public static bool BansCodePoints
	{
		[Inline]
		get => true;
	}

	[Inline]
	public static bool AllowsCodePoint(uint32 c)
	{
		if (c < 0x200E)
			return true;
		return !(c == 0x200E || c == 0x200F || (c >= 0x202A && c <= 0x202E) || (c >= 0x2066 && c <= 0x2069) || c == 0xFEFF);
	}

	public static void AppendBanned(String message, uint32 cp)
	{
		if (cp == 0xFEFF)
		{
			message.Append("A byte order mark (U+FEFF) may only appear at the start of a document");
			return;
		}
		message.Append("The code point ");
		Hex.AppendCodePointName(message, cp);
		message.Append(" may not appear literally in a KDL document; use an escape in a quoted string");
	}

	[Inline]
	public static int NewlineLength(char8* text, int pos, int end) => KdlChar.NewlineLength(text, pos, end);

	[Inline]
	public static uint64 MayHoldNewline(uint64 word) => Swar.BytesBelow0E(word) | Swar.BytesEqual(word, 0xC2) | Swar.BytesEqual(word, 0xE2);

	public static bool OnlyAsciiNewlines
	{
		[Inline]
		get => false;
	}

	/// @brief The cursor settings of a read config.
	/// @param config The read config.
	/// @return The settings (a leading BOM skipped; UTF-16/32 input reported as such).
	public static InputSettings InputSettingsOf(KdlReadConfig config)
	{
		InputSettings settings = default;
		settings.mMaxInputBytes = config.MaxInputBytes;
		settings.mMaxTokenBytes = config.MaxTokenBytes;
		settings.mStreamBufferBytes = config.StreamBufferBytes;
		settings.mBom = .Skip;
		settings.mFormatName = "KDL";
		return settings;
	}

	/// @brief An input error from FormatCore's cursors as a KDL error (its message copied).
	/// @param error The input error.
	/// @return The KDL error.
	public static KdlParseError ErrorOf(InputError error)
	{
		return KdlParseError(ErrorKindOf(error.mKind), error.mMessage, error.mLine, error.mColumn, error.mOffset, error.mLength);
	}

	/// @brief KDL's error kind for an input error from FormatCore's cursors and validator.
	/// @param kind The input error's kind.
	/// @return The KDL kind.
	public static KdlErrorKind ErrorKindOf(InputErrorKind kind)
	{
		switch (kind)
		{
		case .InvalidUtf8, .InvalidEncoding, .UnsupportedEncoding:
			return .InvalidUtf8;
		case .InvalidChar, .ByteOrderMark:
			return .DisallowedCodePoint;
		case .ResourceLimitExceeded:
			return .ResourceLimitExceeded;
		case .IoError:
			return .IoError;
		}
	}
}
