Module: protocol-buffers-impl
Synopsis: Support for the protobuf generated code. Base classes, introspection support, etc.


// The root of the type hierarchy for generated code objects.  This class is
// the superclass of every run-time protobuf instance, so no slots should be
// added to it unless absolutely necessary.
define sealed abstract class <protocol-buffer-object> (<object>) end;

// Tracking the parent descriptor makes it possible for the code generator to
// determine the full Dylan name, which is based on the path from file level to
// the message/enum definition. FileDescriptorSet has no parent.
// FileDescriptorProto may or may not have a parent. Messages, enums, fields,
// etc. always have a parent once the parser has finished with them.
//
// Parents are kept in a weak side table rather than in a slot on
// <protocol-buffer-object> so that ordinary messages don't pay for a slot that
// only the parser and code generator use.
define constant $descriptor-parents :: <table> = make(<table>, weak: #"key");

define function descriptor-parent
    (descriptor :: <protocol-buffer-object>)
 => (parent :: false-or(<protocol-buffer-object>))
  element($descriptor-parents, descriptor, default: #f)
end function;

define function descriptor-parent-setter
    (parent :: false-or(<protocol-buffer-object>),
     descriptor :: <protocol-buffer-object>)
 => (parent :: false-or(<protocol-buffer-object>))
  if (parent)
    $descriptor-parents[descriptor] := parent
  else
    remove-key!($descriptor-parents, descriptor);
    parent
  end
end function;

/* TODO:
define class <protocol-buffer-package> (<protocol-buffer-object>)
  constant slot package-bindings = make(<string-table>);

  // TODO: store package-level options
end class;
*/

// Returns the original proto IDL name (in camelCase and not the
// fully-qualified name) of a descriptor.  This just makes it so we don't have
// to figure out everywhere whether to call file-descriptor-proto-name,
// descriptor-proto-name, et al.
define open generic descriptor-name
    (descriptor :: <protocol-buffer-object>) => (name :: <string>);

//
// Messages
//

// Superclass of all generated protocol buffer messages.
define open abstract class <protocol-buffer-message> (<protocol-buffer-object>)
  // Wire format bytes (tags included) for fields that we didn't recognize
  // during deserialization, retained here so that they may be emitted if the
  // message is re-serialized.
  slot %unrecognized-field-bytes :: false-or(<byte-vector>) = #f;
end class;

// The value of an unset field that has explicit presence but whose Dylan type
// can't use #f to mean "unset", i.e., bool fields.
define class <unset> (<object>) end;
define constant $unset :: <unset> = make(<unset>);

// Generated code defines a method on this for each message class, writing all
// known fields in field-number order.
define open generic %write-known-fields
    (message :: <protocol-buffer-message>, out :: <wire-output>) => ();

// Generated code defines a method on this for each message class. It reads
// the value of field `field-number` (whose tag has already been read) and
// returns #t, or returns #f if the field isn't known. If it returns #f the
// caller treats the field as unknown, even if the method read part of it.
define open generic %read-known-field
    (message :: <protocol-buffer-message>, in :: <wire-input>,
     field-number :: <int>, wire-type :: <int>)
 => (handled? :: <bool>);

define method %write-known-fields
    (message :: <protocol-buffer-message>, out :: <wire-output>) => ()
end method;

define method %read-known-field
    (message :: <protocol-buffer-message>, in :: <wire-input>,
     field-number :: <int>, wire-type :: <int>)
 => (handled? :: <bool>)
  #f
end method;

// Write all fields of `message`, known and unknown, to `out`.
define function write-message-fields
    (message :: <protocol-buffer-message>, out :: <wire-output>) => ()
  %write-known-fields(message, out);
  let unknown = message.%unrecognized-field-bytes;
  if (unknown)
    write-bytes(out, unknown);
  end;
end function;

// Read fields from `in` into `message` until the input limit is reached or,
// if `group` is a field number, until the matching end-group tag.
define function read-message-fields
    (message :: <protocol-buffer-message>, in :: <wire-input>,
     #key group :: false-or(<int>))
 => ()
  iterate loop ()
    let tag-start = in.wire-input-position;
    let (field-number, wire-type) = read-tag(in);
    case
      ~field-number =>
        if (group)
          wire-error("unterminated group for field %d", group);
        end;
      wire-type == $wire-type-egroup =>
        if (field-number ~== group)
          wire-error("unexpected end-group tag for field %d", field-number);
        end;
      otherwise =>
        let value-start = in.wire-input-position;
        if (~%read-known-field(message, in, field-number, wire-type))
          in.wire-input-position := value-start;
          skip-field(in, field-number, wire-type);
          add-unrecognized-field-bytes(message, in.wire-input-bytes,
                                       tag-start, in.wire-input-position);
        end;
        loop();
    end case;
  end iterate;
end function;

define function add-unrecognized-field-bytes
    (message :: <protocol-buffer-message>, bytes :: <byte-vector>,
     start :: <int>, _end :: <int>) => ()
  let old = message.%unrecognized-field-bytes;
  let old-size = iff(old, old.size, 0);
  let new = make(<byte-vector>, size: old-size + _end - start);
  if (old)
    copy-bytes(new, 0, old, 0, old-size);
  end;
  copy-bytes(new, old-size, bytes, start, _end - start);
  message.%unrecognized-field-bytes := new;
end function;

// Generated code defines a method on this for each message class that has
// required fields or message-typed fields. It adds the names of unset required
// fields to `missing`, each prefixed with `prefix`, recursing into
// message-typed fields.
define open generic %collect-missing-fields
    (message :: <protocol-buffer-message>, prefix :: <string>, missing :: <vector*>)
 => ();

define method %collect-missing-fields
    (message :: <protocol-buffer-message>, prefix :: <string>, missing :: <vector*>)
 => ()
end method;

// Exported
//
// Return the paths of required fields that are not set in `message` or in any
// message it contains, for example #["name", "phones[2].number"].
define function missing-required-fields
    (message :: <protocol-buffer-message>) => (paths :: <seq>)
  let missing = make(<vector*>);
  %collect-missing-fields(message, "", missing);
  missing
end function;

// Exported
//
// Are all required fields of `message`, and of all messages it contains, set?
define function message-initialized?
    (message :: <protocol-buffer-message>) => (initialized? :: <bool>)
  empty?(missing-required-fields(message))
end function;

define class <missing-required-fields-error> (<protocol-buffer-error>) end;

define function check-initialized
    (message :: <protocol-buffer-message>) => ()
  let missing = missing-required-fields(message);
  if (~empty?(missing))
    error(make(<missing-required-fields-error>,
               format-string: "%s is missing required fields: %s",
               format-arguments: list(object-class(message), join(missing, ", "))));
  end;
end function;

// Exported
//
// Serialize `message` to the protobuf binary wire format. Unless `partial?` is
// true, signal <missing-required-fields-error> if any required field is unset.
define function serialize-message
    (message :: <protocol-buffer-message>, #key partial? :: <bool>)
 => (bytes :: <byte-vector>)
  if (~partial?)
    check-initialized(message);
  end;
  let out = make(<wire-output>);
  write-message-fields(message, out);
  wire-output-contents(out)
end function;

// Exported
//
// Parse `bytes` (protobuf binary wire format) into a new instance of `class`,
// or merge them into `class` if it is a message instance rather than a class.
// Fields that are already set are overwritten (singular scalars), merged
// (singular messages), or appended to (repeated fields), per the protobuf
// spec. Unless `partial?` is true, signal <missing-required-fields-error> if
// any required field is unset after parsing.
define generic parse-message
    (class-or-message, bytes :: <byte-vector>, #key start, end: _end, partial?)
 => (message :: <protocol-buffer-message>);

define method parse-message
    (class :: subclass(<protocol-buffer-message>), bytes :: <byte-vector>,
     #key start :: <int> = 0, end: _end :: false-or(<int>), partial? :: <bool>)
 => (message :: <protocol-buffer-message>)
  parse-message(make(class), bytes, start: start, end: _end, partial?: partial?)
end method;

define method parse-message
    (message :: <protocol-buffer-message>, bytes :: <byte-vector>,
     #key start :: <int> = 0, end: _end :: false-or(<int>), partial? :: <bool>)
 => (message :: <protocol-buffer-message>)
  let in = make(<wire-input>, bytes: bytes, start: start, end: _end | bytes.size);
  read-message-fields(message, in);
  if (~partial?)
    check-initialized(message);
  end;
  message
end method;

// Exported
//
// Return a deep copy of `message`, including unknown fields.
define function copy-message
    (message :: <protocol-buffer-message>) => (copy :: <protocol-buffer-message>)
  parse-message(object-class(message), serialize-message(message, partial?: #t),
                partial?: #t)
end function;

// Exported
//
// Are `m1` and `m2` instances of the same class with the same field values
// (including unknown fields)? Two fields are equal if one is unset and the
// other is explicitly set to the default value only for fields without
// explicit presence.
define function message=
    (m1 :: <protocol-buffer-message>, m2 :: <protocol-buffer-message>)
 => (equal? :: <bool>)
  m1 == m2
    | (object-class(m1) == object-class(m2)
         & serialize-message(m1, partial?: #t) = serialize-message(m2, partial?: #t))
end function;

define method \=
    (m1 :: <protocol-buffer-message>, m2 :: <protocol-buffer-message>)
 => (equal? :: <bool>)
  message=(m1, m2)
end method;

// Used by generated code for 64-bit [default = ...] values that are too large
// to be Dylan integer literals.
define function %integer-default (text :: <string>) => (n :: <big-int>)
  let negative? = text[0] == '-';
  let n = 0;
  for (i from iff(negative?, 1, 0) below text.size)
    n := big-+(big-*(n, 10), as(<int>, text[i]) - as(<int>, '0'));
  end;
  iff(negative?, big--(0, n), n)
end function;

// Used by generated code for bytes [default = ...] values.
define function %bytes-default (text :: <string>) => (bytes :: <byte-vector>)
  let bytes = make(<byte-vector>, size: text.size);
  copy-bytes(bytes, 0, text, 0, text.size);
  bytes
end function;

//
// Enums
//

// Superclass of all generated protocol buffer enums.
define open abstract class <protocol-buffer-enum> (<protocol-buffer-object>)
  constant slot enum-value-name :: <string>,
    required-init-keyword: name:;
  constant slot enum-value :: <int32>,
    required-init-keyword: value:;
end class;

// This is a quick and dirty way to manage enum name <-> value mappings.
// Is there a better way? (This is not thread safe for one thing.)
define constant $enum-mappings-name2value = make(<table>); // class -> <string-table>
define constant $enum-mappings-value2name = make(<table>); // class -> <table>

define method make
    (class :: subclass(<protocol-buffer-enum>), #key name :: <string>, value :: <int32>)
 => (enum :: <protocol-buffer-enum>)
  let enum = next-method();

  // Unknown values (see enum-value-or-unknown) have an empty name and aren't
  // registered, so each one read from the wire is a new instance.
  if (~empty?(name))
    let name2value = element($enum-mappings-name2value, class, default: #f);
    if (~name2value)
      name2value := make(<string-table>);
      $enum-mappings-name2value[class] := name2value;
    end;
    name2value[name] := enum;

    let value2name = element($enum-mappings-value2name, class, default: #f);
    if (~value2name)
      value2name := make(<table>);
      $enum-mappings-value2name[class] := value2name;
    end;
    // With allow_alias several names have the same value; the first wins.
    if (~element(value2name, value, default: #f))
      value2name[value] := enum;
    end;
  end;

  enum
end method;

define function enum-name-to-enum
    (class :: subclass(<protocol-buffer-enum>), name :: <string>)
 => (value :: false-or(<protocol-buffer-enum>))
  let name2value = element($enum-mappings-name2value, class, default: #f)
    | pb-error("%= does not name a generated protocol buffer enum class", class);
  element(name2value, name, default: #f)
end function;

define function enum-value-to-enum
    (class :: subclass(<protocol-buffer-enum>), value :: <int32>)
 => (name :: false-or(<protocol-buffer-enum>))
  let value2name = element($enum-mappings-value2name, class, default: #f)
    | pb-error("%= does not name a generated protocol buffer enum class", class);
  element(value2name, value, default: #f)
end function;

// Return the enum instance for `value`, creating an instance with an empty
// name if `value` isn't one of the values defined in the .proto file. Open
// enums (proto3) must preserve unknown values.
define function enum-value-or-unknown
    (class :: subclass(<protocol-buffer-enum>), value :: <int32>)
 => (enum :: <protocol-buffer-enum>)
  enum-value-to-enum(class, value)
    | make(class, name: "", value: value)
end function;

define function enum-name-to-value
    (class :: subclass(<protocol-buffer-enum>), name :: <string>)
 => (value :: false-or(<int32>))
  let enum = enum-name-to-enum(class, name);
  enum & enum.enum-value
end function;

define function enum-value-to-name
    (class :: subclass(<protocol-buffer-enum>), value :: <int32>)
 => (name :: false-or(<string>))
  let enum = enum-value-to-enum(class, value);
  enum & enum.enum-value-name
end function;

//
// Misc
//

// A set of constants to identify the scalar types defined in the protobuf
// spec.  https://developers.google.com/protocol-buffers/docs/proto3#scalar
define enum-class <scalar-type> (<object>)
  constant slot scalar-type-to-wire-type :: <int>, required-init-keyword: wire-type:;

  $bool     (wire-type: $wire-type-varint);
  $int32    (wire-type: $wire-type-varint);
  $int64    (wire-type: $wire-type-varint);
  $sint32   (wire-type: $wire-type-varint);
  $sint64   (wire-type: $wire-type-varint);
  $uint32   (wire-type: $wire-type-varint);
  $uint64   (wire-type: $wire-type-varint);

  $fixed32  (wire-type: $wire-type-i32);
  $float    (wire-type: $wire-type-i32);
  $sfixed32 (wire-type: $wire-type-i32);

  $double   (wire-type: $wire-type-i64);
  $fixed64  (wire-type: $wire-type-i64);
  $sfixed64 (wire-type: $wire-type-i64);

  $bytes    (wire-type: $wire-type-len);
  $string   (wire-type: $wire-type-len);
end enum-class;

ignore($scalar-type-instances);



//
// Introspection
//

define class <introspection-data> (<object>)
  constant slot introspection-full-name :: <string>,
    required-init-keyword: full-name:;
  constant slot introspection-descriptor :: <protocol-buffer-object>,
    required-init-keyword: descriptor:;
  // This is a class for messages and enums but #f for fields.
  constant slot introspection-class :: false-or(<class>) = #f,
    init-keyword: class:;
end class;

define class <field-introspection-data> (<introspection-data>)
  constant slot introspection-getter :: <func>,
    required-init-keyword: getter:;
  constant slot introspection-setter :: <func>,
    required-init-keyword: setter:;
  constant slot introspection-adder :: false-or(<func>) = #f,
    init-keyword: adder:;
end class;

define constant $introspection-data = make(<table>);

// Maps fully-qualified name to an <introspection-data> instance.
define constant $introspection-data-by-name = make(<string-table>);

// Called by generated code.  If you change this you'll want to create a
// backward compatibility function which you can remove after regenerating
// descriptor-pb.dylan and before comitting your changes. The name "store" and
// the #rest args are to keep the generated code somewhat concise.
define function store
    (name :: <string>, desc :: <protocol-buffer-object>, #rest args) => ()
  let (one, two, three) = apply(values, args);
  let idata
    = select (one by instance?)
        <class> =>
          // message or enum class
          make(<introspection-data>,
               full-name: name, descriptor: desc, class: one);
        <protocol-buffer-enum> =>
          // enum value
          make(<introspection-data>,
               full-name: name, descriptor: desc, class: object-class(one));
        <func> =>
          make(<field-introspection-data>,
               full-name: name, descriptor: desc,
               getter: one, setter: two, adder: three);
        otherwise =>
          pb-error("protobuf bug: bad introspection data for store(%=, %=, %=, ...)",
                   name, desc, one);
      end;
  for (object in list(name, desc, one, two, three))
    if (object)
      let table = iff(instance?(object, <string>),
                      $introspection-data-by-name,
                      $introspection-data);
      let old = element(table, object, default: #f);
      // Remove this check once introspection code is complete...
      old & pb-error("protobuf bug: attempt to store duplicate introspection data for %=",
                     old.introspection-full-name);
      table[object] := idata;
    end;
  end;
end function;

// Lookup introspection data for `key`, which may be a field getter/setter
// function, a message class, an enum class, an enum constant, or the
// fully-qualified name of any protobuf entity. (No leading '.' allowed.)
define generic introspect
    (key) => (i :: false-or(<introspection-data>));

define method introspect
    (key :: <object>) => (i :: false-or(<introspection-data>))
  element($introspection-data, key, default: #f)
end method;

define method introspect
    (fully-qualified-name :: <string>) => (i :: false-or(<introspection-data>))
  if (empty?(fully-qualified-name))
    pb-error("the empty string does not name any protocol buffer entity");
  end;
  element($introspection-data-by-name, fully-qualified-name, default: #f)
end method;
