Module: protocol-buffers-impl
Synopsis: Low-level encoding and decoding of the protobuf binary wire format.

// https://protobuf.dev/programming-guides/encoding/
//
// Conventions:
//
// * 32-bit values are always plain Dylan integers.
//
// * 64-bit values are <big-int> (generic-arithmetic <integer>), which may in
//   fact be a plain fixnum when the value is small enough. All 64-bit
//   arithmetic is done with the big-* operations so that values outside the
//   fixnum range work correctly.
//
// * A varint on the wire is always an unsigned 64-bit quantity; signed types
//   are converted to and from their two's complement unsigned representation
//   at the edges.

// Wire types
// 0  Varint            int32, int64, uint32, uint64, sint32, sint64, bool, enum
// 1  64-bit            fixed64, sfixed64, double
// 2  Length-delimited  string, bytes, embedded messages, packed repeated fields
// 3  Start group       groups (deprecated)
// 4  End group         groups (deprecated)
// 5  32-bit            fixed32, sfixed32, float
define constant $wire-type-varint :: <int> = 0;
define constant $wire-type-i64    :: <int> = 1;
define constant $wire-type-len    :: <int> = 2;
define constant $wire-type-sgroup :: <int> = 3;
define constant $wire-type-egroup :: <int> = 4;
define constant $wire-type-i32    :: <int> = 5;

define constant $two^32 :: <int> = 2 ^ 32;
define constant $two^64 :: <big-int> = big-^(2, 64);
define constant $max-uint32-mask :: <int> = $two^32 - 1;

// Errors signaled while decoding malformed input.
define class <wire-format-error> (<protocol-buffer-error>) end;

define function wire-error
    (format-string :: <string>, #rest args)
  error(make(<wire-format-error>,
             format-string: format-string,
             format-arguments: args))
end function;

// Make a field tag that precedes the field data itself. The tag is the
// combination of a wire type (3 bits) and a field number (29 bits).
define function make-wire-tag
    (field-number :: <int>, wire-type :: <int>) => (tag :: <int>)
  logior(ash<<(field-number, 3), wire-type)
end;



//
// Zigzag encoding (sint32, sint64)
//

define function zigzag-encode-32
    (n :: <int>) => (_ :: <int>)
  logand(logxor(ash<<(n, 1), ash>>(n, 31)), $max-uint32-mask)
end;

define function zigzag-decode-32
    (n :: <int>) => (_ :: <int>)
  logxor(ash>>(n, 1), - logand(n, 1))
end;

define function zigzag-encode-64
    (n :: <big-int>) => (_ :: <big-int>)
  if ((n >= 0))
    big-*(n, 2)
  else
    big--(big-*(big--(0, n), 2), 1)
  end
end;

define function zigzag-decode-64
    (n :: <big-int>) => (_ :: <big-int>)
  if (zero?(big-logand(n, 1)))
    big-ash(n, -1)
  else
    big--(0, big-ash(big-+(n, 1), -1))
  end
end;


//
// Two's complement conversions
//

// Convert a signed 64-bit value to the unsigned value with the same bits.
define inline function int64->uint64
    (n :: <big-int>) => (u :: <big-int>)
  iff((n < 0), big-+(n, $two^64), n)
end;

// Convert an unsigned 64-bit value to the signed value with the same bits.
define inline function uint64->int64
    (u :: <big-int>) => (n :: <big-int>)
  iff((u > $max-int64), big--(u, $two^64), u)
end;

// The low 32 bits of `u` as an unsigned integer.
define inline function low-32-bits
    (u :: <big-int>) => (n :: <int>)
  if (instance?(u, <int>))
    logand(u, $max-uint32-mask)
  else
    big-logand(u, $max-uint32-mask)
  end
end;

define inline function uint32->int32
    (u :: <int>) => (n :: <int>)
  iff(u > $max-int32, u - $two^32, u)
end;

define inline function int32->uint32
    (n :: <int>) => (u :: <int>)
  iff(n < 0, n + $two^32, n)
end;


//
// Output
//

// A growable sequence of bytes into which values are encoded.
define sealed class <wire-output> (<object>)
  slot wire-output-bytes :: <byte-vector> = make(<byte-vector>, size: 64);
  slot wire-output-size :: <int> = 0;
end class;

define function ensure-capacity
    (out :: <wire-output>, nbytes :: <int>) => (bytes :: <byte-vector>)
  let bytes = out.wire-output-bytes;
  let needed = out.wire-output-size + nbytes;
  if (needed > bytes.size)
    let new = make(<byte-vector>, size: max(needed, bytes.size * 2));
    copy-bytes(new, 0, bytes, 0, out.wire-output-size);
    out.wire-output-bytes := new;
    new
  else
    bytes
  end
end function;

define inline function write-byte
    (out :: <wire-output>, byte :: <int>) => ()
  let bytes = ensure-capacity(out, 1);
  bytes[out.wire-output-size] := byte;
  out.wire-output-size := out.wire-output-size + 1;
end function;

define function write-bytes
    (out :: <wire-output>, src :: <seq>,
     #key start :: <int> = 0, end: _end :: <int> = src.size) => ()
  let n = _end - start;
  let bytes = ensure-capacity(out, n);
  let pos = out.wire-output-size;
  copy-bytes(bytes, pos, src, start, n);
  out.wire-output-size := pos + n;
end function;

// Return the bytes written so far.
define function wire-output-contents
    (out :: <wire-output>) => (bytes :: <byte-vector>)
  let bytes = make(<byte-vector>, size: out.wire-output-size);
  copy-bytes(bytes, 0, out.wire-output-bytes, 0, out.wire-output-size);
  bytes
end function;

// Write `n`, which must be in the range [0, 2^64), as a varint.
define function write-varint
    (out :: <wire-output>, n :: <big-int>) => ()
  if (instance?(n, <int>))
    if (n < 0)
      pb-error("write-varint: negative value %d", n);
    end;
    iterate loop (n :: <int> = n)
      if (n < 128)
        write-byte(out, n);
      else
        write-byte(out, logior(128, logand(n, 127)));
        loop(ash>>(n, 7));
      end;
    end;
  else
    if ((n < 0) | (n >= $two^64))
      pb-error("write-varint: value out of range: %d", n);
    end;
    // Peel off 7 bits at a time until the remainder is a fixnum.
    iterate loop (n :: <big-int> = n)
      if (instance?(n, <int>))
        write-varint(out, n);
      else
        write-byte(out, logior(128, big-logand(n, 127)));
        loop(big-ash(n, -7));
      end;
    end;
  end;
end function;

define function write-tag
    (out :: <wire-output>, field-number :: <int>, wire-type :: <int>) => ()
  write-varint(out, make-wire-tag(field-number, wire-type));
end function;

define function write-int32 (out :: <wire-output>, n :: <int>) => ()
  // Negative int32 values are sign-extended to 64 bits, so take 10 bytes.
  write-varint(out, iff(n < 0, big-+(n, $two^64), n));
end;

define function write-int64 (out :: <wire-output>, n :: <big-int>) => ()
  write-varint(out, int64->uint64(n));
end;

define function write-uint32 (out :: <wire-output>, n :: <int>) => ()
  write-varint(out, n);
end;

define function write-uint64 (out :: <wire-output>, n :: <big-int>) => ()
  write-varint(out, n);
end;

define function write-sint32 (out :: <wire-output>, n :: <int>) => ()
  write-varint(out, zigzag-encode-32(n));
end;

define function write-sint64 (out :: <wire-output>, n :: <big-int>) => ()
  write-varint(out, zigzag-encode-64(n));
end;

define function write-bool (out :: <wire-output>, b :: <bool>) => ()
  write-byte(out, iff(b, 1, 0));
end;

define function write-enum (out :: <wire-output>, e :: <protocol-buffer-enum>) => ()
  write-int32(out, e.enum-value);
end;

define function write-fixed32 (out :: <wire-output>, n :: <int>) => ()
  write-byte(out, logand(n, 255));
  write-byte(out, logand(ash>>(n, 8), 255));
  write-byte(out, logand(ash>>(n, 16), 255));
  write-byte(out, logand(ash>>(n, 24), 255));
end;

define function write-sfixed32 (out :: <wire-output>, n :: <int>) => ()
  write-fixed32(out, int32->uint32(n));
end;

define function write-fixed64 (out :: <wire-output>, n :: <big-int>) => ()
  write-fixed32(out, low-32-bits(n));
  write-fixed32(out, low-32-bits(big-ash(n, -32)));
end;

define function write-sfixed64 (out :: <wire-output>, n :: <big-int>) => ()
  write-fixed64(out, int64->uint64(n));
end;

define function write-float (out :: <wire-output>, f :: <single-float>) => ()
  write-fixed32(out, logand(as(<int>, decode-single-float(f)), $max-uint32-mask));
end;

define function write-double (out :: <wire-output>, d :: <double-float>) => ()
  let (low, high) = decode-double-float(d);
  write-fixed32(out, logand(as(<int>, low), $max-uint32-mask));
  write-fixed32(out, logand(as(<int>, high), $max-uint32-mask));
end;

// Strings are written as their UTF-8 bytes. Dylan <byte-string>s are assumed
// to already contain UTF-8.
define function write-string (out :: <wire-output>, s :: <string>) => ()
  write-varint(out, s.size);
  write-bytes(out, s);
end;

define function write-bytes-field (out :: <wire-output>, b :: <seq>) => ()
  write-varint(out, b.size);
  write-bytes(out, b);
end;

// Write a length-delimited embedded message.
define function write-message (out :: <wire-output>, msg :: <protocol-buffer-message>) => ()
  let sub = make(<wire-output>);
  write-message-fields(msg, sub);
  write-varint(out, sub.wire-output-size);
  write-bytes(out, sub.wire-output-bytes, end: sub.wire-output-size);
end;

// Write a group's fields followed by the end-group tag. The start-group tag
// has already been written by the caller.
define function write-group
    (out :: <wire-output>, msg :: <protocol-buffer-message>, field-number :: <int>) => ()
  write-message-fields(msg, out);
  write-tag(out, field-number, $wire-type-egroup);
end;

// Write a packed repeated field: tag, length, then each element written with
// `writer`.
define function write-packed
    (out :: <wire-output>, field-number :: <int>, elements :: <seq>,
     writer :: <func>) => ()
  if (~empty?(elements))
    let sub = make(<wire-output>);
    for (e in elements)
      writer(sub, e);
    end;
    write-tag(out, field-number, $wire-type-len);
    write-varint(out, sub.wire-output-size);
    write-bytes(out, sub.wire-output-bytes, end: sub.wire-output-size);
  end;
end function;


//
// Input
//

// A view onto a sequence of bytes from which values are decoded. `limit` is
// the end of the current message; it is temporarily reduced while decoding an
// embedded message.
define sealed class <wire-input> (<object>)
  constant slot wire-input-bytes :: <byte-vector>,
    required-init-keyword: bytes:;
  slot wire-input-position :: <int> = 0,
    init-keyword: start:;
  slot wire-input-limit :: <int>,
    init-keyword: end:;
end class;

define method initialize (in :: <wire-input>, #key end: _end) => ()
  next-method();
  if (~_end)
    in.wire-input-limit := in.wire-input-bytes.size;
  end;
end method;

define inline function at-limit? (in :: <wire-input>) => (_ :: <bool>)
  in.wire-input-position >= in.wire-input-limit
end;

define function read-byte (in :: <wire-input>) => (byte :: <int>)
  let pos = in.wire-input-position;
  if (pos >= in.wire-input-limit)
    wire-error("unexpected end of input at byte %d", pos);
  end;
  in.wire-input-position := pos + 1;
  in.wire-input-bytes[pos]
end function;

define function read-raw-bytes
    (in :: <wire-input>, n :: <int>) => (bytes :: <byte-vector>)
  let pos = in.wire-input-position;
  if (n < 0 | pos + n > in.wire-input-limit)
    wire-error("length %d at byte %d runs past end of input", n, pos);
  end;
  let bytes = make(<byte-vector>, size: n);
  copy-bytes(bytes, 0, in.wire-input-bytes, pos, n);
  in.wire-input-position := pos + n;
  bytes
end function;

// Read a varint, returning an unsigned value in [0, 2^64). Bits past the 64th
// are discarded, as in the reference implementation.
define function read-varint (in :: <wire-input>) => (n :: <big-int>)
  // The first 8 bytes hold at most 56 bits so they fit in a fixnum.
  iterate loop (result :: <int> = 0, shift :: <int> = 0)
    let byte = read-byte(in);
    let result = logior(result, ash<<(logand(byte, 127), shift));
    if (byte < 128)
      result
    elseif (shift < 49)
      loop(result, shift + 7)
    else
      // Bytes 9 and 10.
      iterate big-loop (result :: <big-int> = result, shift :: <int> = 56, count :: <int> = 9)
        let byte = read-byte(in);
        let result = big-logior(result, big-ash(logand(byte, 127), shift));
        if (byte < 128)
          big-logand(result, $max-uint64)
        elseif (count >= 10)
          wire-error("varint longer than 10 bytes at byte %d", in.wire-input-position);
        else
          big-loop(result, shift + 7, count + 1)
        end
      end
    end
  end
end function;

// Returns the field number and wire type, or #f if at the end of input.
define function read-tag
    (in :: <wire-input>) => (field-number :: false-or(<int>), wire-type :: <int>)
  if (at-limit?(in))
    values(#f, 0)
  else
    let tag = read-varint(in);
    if (~instance?(tag, <int>) | tag > $max-uint32-mask)
      wire-error("invalid tag %d", tag);
    end;
    let field-number = ash>>(tag, 3);
    let wire-type = logand(tag, 7);
    if (field-number == 0 | wire-type > 5)
      wire-error("invalid tag %d (field %d, wire type %d)", tag, field-number, wire-type);
    end;
    values(field-number, wire-type)
  end
end function;

define function read-int32 (in :: <wire-input>) => (n :: <int>)
  uint32->int32(low-32-bits(read-varint(in)))
end;

define function read-int64 (in :: <wire-input>) => (n :: <big-int>)
  uint64->int64(read-varint(in))
end;

define function read-uint32 (in :: <wire-input>) => (n :: <int>)
  low-32-bits(read-varint(in))
end;

define function read-uint64 (in :: <wire-input>) => (n :: <big-int>)
  read-varint(in)
end;

define function read-sint32 (in :: <wire-input>) => (n :: <int>)
  zigzag-decode-32(low-32-bits(read-varint(in)))
end;

define function read-sint64 (in :: <wire-input>) => (n :: <big-int>)
  zigzag-decode-64(read-varint(in))
end;

define function read-bool (in :: <wire-input>) => (b :: <bool>)
  let n = read-varint(in);
  ~(instance?(n, <int>) & zero?(n))
end;

define function read-fixed32 (in :: <wire-input>) => (n :: <int>)
  let b0 = read-byte(in);
  let b1 = read-byte(in);
  let b2 = read-byte(in);
  let b3 = read-byte(in);
  logior(b0, ash<<(b1, 8), ash<<(b2, 16), ash<<(b3, 24))
end;

define function read-sfixed32 (in :: <wire-input>) => (n :: <int>)
  uint32->int32(read-fixed32(in))
end;

define function read-fixed64 (in :: <wire-input>) => (n :: <big-int>)
  let low = read-fixed32(in);
  let high = read-fixed32(in);
  big-+(big-ash(high, 32), low)
end;

define function read-sfixed64 (in :: <wire-input>) => (n :: <big-int>)
  uint64->int64(read-fixed64(in))
end;

define function read-float (in :: <wire-input>) => (f :: <single-float>)
  encode-single-float(as(<machine-word>, read-fixed32(in)))
end;

define function read-double (in :: <wire-input>) => (d :: <double-float>)
  let low = read-fixed32(in);
  let high = read-fixed32(in);
  encode-double-float(as(<machine-word>, low), as(<machine-word>, high))
end;

define function read-length (in :: <wire-input>) => (n :: <int>)
  let n = read-varint(in);
  if (~instance?(n, <int>) | n > in.wire-input-limit - in.wire-input-position)
    wire-error("invalid length %d at byte %d", n, in.wire-input-position);
  end;
  n
end function;

define function read-bytes-field (in :: <wire-input>) => (b :: <byte-vector>)
  read-raw-bytes(in, read-length(in))
end;

define function read-string (in :: <wire-input>) => (s :: <string>)
  let n = read-length(in);
  let s = make(<byte-string>, size: n);
  let pos = in.wire-input-position;
  copy-bytes(s, 0, in.wire-input-bytes, pos, n);
  in.wire-input-position := pos + n;
  s
end;

// Call `reader` with `in` limited to the next length-delimited chunk, then
// restore the limit.
define function call-with-length-limit
    (in :: <wire-input>, reader :: <func>) => (#rest values)
  let n = read-length(in);
  let old-limit = in.wire-input-limit;
  let new-limit = in.wire-input-position + n;
  in.wire-input-limit := new-limit;
  block ()
    let (#rest vals) = reader(in);
    if (in.wire-input-position ~= new-limit)
      wire-error("embedded data did not end at byte %d", new-limit);
    end;
    apply(values, vals)
  cleanup
    in.wire-input-limit := old-limit;
  end
end function;

// Read a length-delimited embedded message, merging it into `msg`.
define function read-message
    (in :: <wire-input>, msg :: <protocol-buffer-message>)
 => (msg :: <protocol-buffer-message>)
  call-with-length-limit(in, method (in) read-message-fields(msg, in) end);
  msg
end function;

// Read group fields into `msg` up to the matching end-group tag.
define function read-group
    (in :: <wire-input>, msg :: <protocol-buffer-message>, field-number :: <int>)
 => (msg :: <protocol-buffer-message>)
  read-message-fields(msg, in, group: field-number);
  msg
end function;

// Read a packed repeated field, calling `adder` on each element read by
// `reader`.
define function read-packed
    (in :: <wire-input>, reader :: <func>, adder :: <func>) => ()
  call-with-length-limit(in,
                         method (in)
                           while (~at-limit?(in))
                             adder(reader(in));
                           end;
                         end);
end function;

// Skip over the value of a field with the given wire type, whose tag has
// already been read.
define function skip-field
    (in :: <wire-input>, field-number :: <int>, wire-type :: <int>) => ()
  select (wire-type)
    $wire-type-varint => read-varint(in);
    $wire-type-i64 => read-raw-bytes(in, 8);
    $wire-type-len => read-raw-bytes(in, read-length(in));
    $wire-type-i32 => read-raw-bytes(in, 4);
    $wire-type-sgroup =>
      iterate loop ()
        let (fnum, wtype) = read-tag(in);
        case
          ~fnum =>
            wire-error("unterminated group for field %d", field-number);
          wtype == $wire-type-egroup =>
            if (fnum ~== field-number)
              wire-error("mismatched end-group tag: expected %d, got %d",
                         field-number, fnum);
            end;
          otherwise =>
            skip-field(in, fnum, wtype);
            loop();
        end;
      end;
    $wire-type-egroup =>
      wire-error("unexpected end-group tag for field %d", field-number);
    otherwise =>
      wire-error("invalid wire type %d for field %d", wire-type, field-number);
  end;
end function;

define function check-wire-type
    (field-number :: <int>, expected :: <int>, actual :: <int>) => ()
  if (expected ~== actual)
    wire-error("field %d: expected wire type %d, got %d", field-number, expected, actual);
  end;
end function;
