Module: protocol-buffers-impl
Synopsis: Interpret options, as protoc does after parsing.

// The parser stores every option (other than default and json_name) as an
// UninterpretedOption. Here each one is resolved against the options message
// it applies to (google.protobuf.FileOptions, FieldOptions, etc., or an
// extension of one of them for custom options) and encoded in the binary
// wire format, using the descriptors in the pool rather than generated code.
// The encoded options are then parsed into the generated options class, so
// standard options end up in their slots and custom options (extensions)
// are kept as unknown fields, in the order they were written. That is what
// protoc does too, so the serialized descriptors match.

// Interpret all options in `file`.
define function interpret-file-options
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>) => ()
  map-file-options(method (options, scope)
                     interpret-options(pool, file, options, scope)
                   end,
                   pool, file);
end function;

// Replace each options message in `file` with the result of calling
// `f(options, scope)`, where scope is the full name of the element the
// options belong to (the package for file options).
define function map-file-options
    (f :: <function>, pool :: <descriptor-pool>, file :: <file-descriptor-proto>) => ()
  let package = file.file-descriptor-proto-package | "";
  local method interpret (options, scope :: <string>)
          options & f(options, scope)
        end;
  // As in protoc, names in file options are looked up as though from an
  // element in the package.
  file.file-descriptor-proto-options
    := interpret(file.file-descriptor-proto-options, concat(package, ".dummy"));
  local method do-message (message :: <descriptor-proto>, scope :: <string>)
          let name = qualify(scope, message.descriptor-proto-name);
          message.descriptor-proto-options
            := interpret(message.descriptor-proto-options, name);
          for (range in message.descriptor-proto-extension-range | #[])
            range.descriptor-proto-extension-range-options
              := interpret(range.descriptor-proto-extension-range-options, name);
          end;
          for (oneof in message.descriptor-proto-oneof-decl | #[])
            oneof.oneof-descriptor-proto-options
              := interpret(oneof.oneof-descriptor-proto-options, qualify(name, oneof.oneof-descriptor-proto-name));
          end;
          for (nested in message.descriptor-proto-nested-type | #[])
            do-message(nested, name);
          end;
        end;
  for (message in file.file-descriptor-proto-message-type | #[])
    do-message(message, package);
  end;
  do-file-fields(method (field, scope)
                   field.field-descriptor-proto-options
                     := interpret(field.field-descriptor-proto-options,
                                  qualify(scope, field.field-descriptor-proto-name));
                 end,
                 pool, file);
  do-file-enums(method (enum, scope)
                  let enum-name = qualify(scope, enum.enum-descriptor-proto-name);
                  enum.enum-descriptor-proto-options
                    := interpret(enum.enum-descriptor-proto-options, enum-name);
                  for (value in enum.enum-descriptor-proto-value)
                    // Enum values are siblings of their enum.
                    value.enum-value-descriptor-proto-options
                      := interpret(value.enum-value-descriptor-proto-options,
                                   qualify(scope, value.enum-value-descriptor-proto-name));
                  end;
                end,
                file);
  for (service in file.file-descriptor-proto-service | #[])
    let service-name = qualify(package, service.service-descriptor-proto-name);
    service.service-descriptor-proto-options
      := interpret(service.service-descriptor-proto-options, service-name);
    for (meth in service.service-descriptor-proto-method | #[])
      meth.method-descriptor-proto-options
        := interpret(meth.method-descriptor-proto-options,
                     qualify(service-name, meth.method-descriptor-proto-name));
    end;
  end;
end function;

// For each options class, the full name of its message type and its
// uninterpreted_option getter.
define function options-type-info
    (options :: <protocol-buffer-message>)
 => (type-name :: <string>, uninterpreted :: <function>, setter :: <function>)
  select (options by instance?)
    <file-options> =>
      values("google.protobuf.FileOptions", file-options-uninterpreted-option,
             file-options-uninterpreted-option-setter);
    <message-options> =>
      values("google.protobuf.MessageOptions", message-options-uninterpreted-option,
             message-options-uninterpreted-option-setter);
    <field-options> =>
      values("google.protobuf.FieldOptions", field-options-uninterpreted-option,
             field-options-uninterpreted-option-setter);
    <oneof-options> =>
      values("google.protobuf.OneofOptions", oneof-options-uninterpreted-option,
             oneof-options-uninterpreted-option-setter);
    <enum-options> =>
      values("google.protobuf.EnumOptions", enum-options-uninterpreted-option,
             enum-options-uninterpreted-option-setter);
    <enum-value-options> =>
      values("google.protobuf.EnumValueOptions", enum-value-options-uninterpreted-option,
             enum-value-options-uninterpreted-option-setter);
    <service-options> =>
      values("google.protobuf.ServiceOptions", service-options-uninterpreted-option,
             service-options-uninterpreted-option-setter);
    <method-options> =>
      values("google.protobuf.MethodOptions", method-options-uninterpreted-option,
             method-options-uninterpreted-option-setter);
    <extension-range-options> =>
      values("google.protobuf.ExtensionRangeOptions",
             extension-range-options-uninterpreted-option,
             extension-range-options-uninterpreted-option-setter);
  end
end function;

// Return a new options object of the same class as `options`, with all of
// its uninterpreted options interpreted. `scope` is the full name of the
// element the options belong to, used to look up custom option names.
define function interpret-options
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>,
     options :: <protocol-buffer-message>, scope :: <string>)
 => (options :: <protocol-buffer-message>)
  let (type-name, uninterpreted, uninterpreted-setter) = options-type-info(options);
  let uninterpreted-options = uninterpreted(options);
  if (~uninterpreted-options | empty?(uninterpreted-options))
    options
  else
    let options-type = find-descriptor(pool, type-name)
      | descriptor-error(file, "%s not found; is descriptor.proto available?", type-name);
    // Options already set directly (map_entry, for example) come first.
    let base = copy-message(options);
    uninterpreted-setter(#f, base);
    let out = make(<wire-output>);
    write-bytes(out, serialize-message(base, partial?: #t));
    for (option in uninterpreted-options)
      interpret-option(pool, file, option, options-type, scope, out);
    end;
    let bytes = canonicalize-fields(pool, wire-output-contents(out), options-type);
    parse-message(object-class(options), bytes, partial?: #t)
  end
end function;

define function option-name-text (option :: <uninterpreted-option>) => (text :: <string>)
  join(option.uninterpreted-option-name, ".",
       key: method (part)
              let name = part.uninterpreted-option-name-part-name-part;
              iff(part.uninterpreted-option-name-part-is-extension,
                  concat("(", name, ")"),
                  name)
            end)
end function;

define function interpret-option
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>,
     option :: <uninterpreted-option>, options-type :: <descriptor-proto>,
     scope :: <string>, out :: <wire-output>)
 => ()
  let name-text = option-name-text(option);
  let parts = option.uninterpreted-option-name;
  // Resolve each part of the name to a field, starting in the options message.
  let path = make(<vector*>);
  let message = options-type;
  for (part in parts, i from 0)
    let part-name = part.uninterpreted-option-name-part-name-part;
    let field
      = if (part.uninterpreted-option-name-part-is-extension)
          let sym = lookup-symbol(pool, file, part-name, scope);
          if (~sym)
            descriptor-error(file, "option %= unknown. Ensure that your proto definition"
                               " file imports the proto which defines the option.",
                             name-text);
          elseif (sym.symbol-kind ~== #"extension")
            descriptor-error(file, "option %=: %s is not an extension",
                             name-text, part-name);
          end;
          let extension = sym.symbol-descriptor;
          if (extension.field-descriptor-proto-extendee
                ~= concat(".", full-name(pool, message)))
            descriptor-error(file, "option %=: %s is not an extension of %s",
                             name-text, part-name, full-name(pool, message));
          end;
          extension
        else
          if (part-name = "uninterpreted_option")
            descriptor-error(file, "option %= must not be set directly", name-text);
          end;
          find-element(message.descriptor-proto-field | #[],
                       method (f) f.field-descriptor-proto-name = part-name end)
            | descriptor-error(file, "option %= unknown", name-text);
        end;
    add!(path, field);
    if (i < parts.size - 1)
      let type = field.field-descriptor-proto-type;
      if (type ~== $type-message & type ~== $type-group)
        descriptor-error(file, "option %=: %s is not a message and has no fields",
                         name-text, part-name);
      end;
      if (field.field-descriptor-proto-label == $field-descriptor-proto-label-label-repeated)
        descriptor-error(file, "option %=: repeated field %s can't have sub-fields",
                         name-text, part-name);
      end;
      message := find-descriptor(pool, field.field-descriptor-proto-type-name);
    end;
  end for;
  // Encode the value, then wrap it in each enclosing message field.
  let leaf = path[path.size - 1];
  let bytes = begin
                let leaf-out = make(<wire-output>);
                encode-option-value(pool, file, option, leaf, name-text, leaf-out);
                wire-output-contents(leaf-out)
              end;
  for (i from path.size - 2 to 0 by -1)
    let wrapped = make(<wire-output>);
    write-submessage(wrapped, path[i], bytes);
    bytes := wire-output-contents(wrapped);
  end;
  write-bytes(out, bytes);
end function;

// Write `contents` (encoded fields) as the value of message or group field `field`.
define function write-submessage
    (out :: <wire-output>, field :: <field-descriptor-proto>, contents :: <byte-vector>)
 => ()
  let number = field.field-descriptor-proto-number;
  if (field.field-descriptor-proto-type == $type-group)
    write-tag(out, number, $wire-type-sgroup);
    write-bytes(out, contents);
    write-tag(out, number, $wire-type-egroup);
  else
    write-tag(out, number, $wire-type-len);
    write-bytes-field(out, contents);
  end;
end function;

// Encode `option`'s value as field `field` (tag included).
define function encode-option-value
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>,
     option :: <uninterpreted-option>, field :: <field-descriptor-proto>,
     name-text :: <string>, out :: <wire-output>)
 => ()
  let type = field.field-descriptor-proto-type;
  let positive = option.uninterpreted-option-positive-int-value;
  let negative = option.uninterpreted-option-negative-int-value;
  let identifier = option.uninterpreted-option-identifier-value;
  local method fail (what)
          descriptor-error(file, "value must be %s for option %=", what, name-text)
        end,
        method integer-value (min, max, what)
          let n = positive | negative | fail(what);
          if (n < min | n > max)
            descriptor-error(file, "value out of range for %s option %=", what, name-text);
          end;
          n
        end;
  select (type)
    $type-message, $type-group =>
      let text = option.uninterpreted-option-aggregate-value
        | fail("an aggregate value in braces");
      let message = find-descriptor(pool, field.field-descriptor-proto-type-name);
      write-submessage(out, field,
                       encode-text-format(pool, file, text, message, name-text));
    otherwise =>
      let value
        = select (type)
            $field-descriptor-proto-type-type-int32,
            $field-descriptor-proto-type-type-sint32,
            $field-descriptor-proto-type-type-sfixed32 =>
              integer-value($min-int32-value, $max-int32-value, "an int32");
            $field-descriptor-proto-type-type-int64,
            $field-descriptor-proto-type-type-sint64,
            $field-descriptor-proto-type-type-sfixed64 =>
              integer-value($min-int64, $max-int64, "an int64");
            $field-descriptor-proto-type-type-uint32,
            $field-descriptor-proto-type-type-fixed32 =>
              integer-value(0, $max-uint32, "a uint32");
            $field-descriptor-proto-type-type-uint64,
            $field-descriptor-proto-type-type-fixed64 =>
              integer-value(0, $max-uint64, "a uint64");
            $field-descriptor-proto-type-type-double,
            $field-descriptor-proto-type-type-float =>
              let d = option.uninterpreted-option-double-value
                        | (positive & decimal-to-double(#f, positive, 0))
                        | (negative & decimal-to-double(#t, big--(0, negative), 0))
                        | (identifier = "inf" & $double-infinity)
                        | (identifier = "nan" & 0.0d0 / 0.0d0)
                        | fail("a number");
              iff(type == $field-descriptor-proto-type-type-float,
                  as(<single-float>, d),
                  d);
            $field-descriptor-proto-type-type-bool =>
              select (identifier by \=)
                "true" => #t;
                "false" => #f;
                otherwise => fail("\"true\" or \"false\"");
              end;
            $field-descriptor-proto-type-type-string =>
              option.uninterpreted-option-string-value | fail("a string");
            $field-descriptor-proto-type-type-bytes =>
              option.uninterpreted-option-string-value | fail("a string");
            $type-enum =>
              let enum = find-descriptor(pool, field.field-descriptor-proto-type-name);
              let value = identifier
                            & find-element(enum.enum-descriptor-proto-value,
                                           method (v)
                                             v.enum-value-descriptor-proto-name = identifier
                                           end);
              if (~value)
                fail(sformat("a value of enum %s", field.field-descriptor-proto-type-name));
              end;
              value.enum-value-descriptor-proto-number;
          end select;
      write-scalar-field(out, field, value);
  end select;
end function;

// Write `value` as field `field`, tag included. Enums are written as
// numbers. Not for messages or groups.
define function write-scalar-field
    (out :: <wire-output>, field :: <field-descriptor-proto>, value) => ()
  let type = field.field-descriptor-proto-type;
  let (wire-type, writer)
    = select (type)
        $field-descriptor-proto-type-type-double   => values($wire-type-i64, write-double);
        $field-descriptor-proto-type-type-float    => values($wire-type-i32, write-float);
        $field-descriptor-proto-type-type-int64    => values($wire-type-varint, write-int64);
        $field-descriptor-proto-type-type-uint64   => values($wire-type-varint, write-uint64);
        $field-descriptor-proto-type-type-int32    => values($wire-type-varint, write-int32);
        $field-descriptor-proto-type-type-fixed64  => values($wire-type-i64, write-fixed64);
        $field-descriptor-proto-type-type-fixed32  => values($wire-type-i32, write-fixed32);
        $field-descriptor-proto-type-type-bool     => values($wire-type-varint, write-bool);
        $field-descriptor-proto-type-type-string   => values($wire-type-len, write-bytes-field);
        $field-descriptor-proto-type-type-bytes    => values($wire-type-len, write-bytes-field);
        $field-descriptor-proto-type-type-uint32   => values($wire-type-varint, write-uint32);
        $field-descriptor-proto-type-type-sfixed32 => values($wire-type-i32, write-sfixed32);
        $field-descriptor-proto-type-type-sfixed64 => values($wire-type-i64, write-sfixed64);
        $field-descriptor-proto-type-type-sint32   => values($wire-type-varint, write-sint32);
        $field-descriptor-proto-type-type-sint64   => values($wire-type-varint, write-sint64);
        $type-enum                                 => values($wire-type-varint, write-int32);
      end;
  write-tag(out, field.field-descriptor-proto-number, wire-type);
  writer(out, value);
end function;

//
// Text format, for aggregate option values
//

// Parse `text`, the body of a text-format message of type `message`, and
// return its fields in the binary wire format.
define function encode-text-format
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>, text :: <string>,
     message :: <descriptor-proto>, name-text :: <string>)
 => (bytes :: <byte-vector>)
  let parser = make(<parser>,
                    lexer: make(<lexer>,
                                stream: make(<string-stream>, contents: text,
                                             direction: #"input"),
                                whitespace?: #f),
                    file-name: sformat("%s: value of option %s",
                                       file.file-descriptor-proto-name, name-text));
  let out = make(<wire-output>);
  parse-text-fields(parser, pool, file, message, out, #f);
  wire-output-contents(out)
end function;

// Parse fields of `message` until `closer` ("}" or ">"), or end of input if
// `closer` is #f.
define function parse-text-fields
    (parser :: <parser>, pool :: <descriptor-pool>, file :: <file-descriptor-proto>,
     message :: <descriptor-proto>, out :: <wire-output>, closer :: false-or(<string>))
 => ()
  iterate loop ()
    let token = peek-token(parser);
    case
      closer & token-is?(token, closer) =>
        consume-token(parser);
      ~token =>
        if (closer)
          parse-error-at(parser, #f, "expected %=", closer);
        end;
      message.descriptor-proto-name = "Any"
        & full-name(pool, message) = "google.protobuf.Any"
        & token-is?(token, "[") =>
        // Expanded Any: [type.googleapis.com/pkg.Message] { ... }
        parse-any-expansion(parser, pool, file, out);
        accept(parser, ",") | accept(parser, ";");
        loop();
      otherwise =>
        let field = parse-text-field-name(parser, pool, message);
        let type = field.field-descriptor-proto-type;
        if (type == $type-message | type == $type-group)
          accept(parser, ":");
        else
          expect-token(parser, ":");
        end;
        if (accept(parser, "["))
          if (~accept(parser, "]"))
            iterate elements ()
              parse-text-value(parser, pool, file, field, out);
              if (accept(parser, ","))
                elements()
              end;
            end;
            expect-token(parser, "]");
          end;
        else
          parse-text-value(parser, pool, file, field, out);
        end;
        accept(parser, ",") | accept(parser, ";");
        loop();
    end case;
  end iterate;
end function;

define function parse-text-field-name
    (parser :: <parser>, pool :: <descriptor-pool>, message :: <descriptor-proto>)
 => (field :: <field-descriptor-proto>)
  let message-name = full-name(pool, message);
  if (accept(parser, "["))
    let token = peek-token(parser);
    let name = parse-dotted-name(parser, leading-dot?: #t);
    expect-token(parser, "]");
    let sym = find-symbol(pool, name);
    if (~sym | sym.symbol-kind ~== #"extension")
      parse-error-at(parser, token, "extension %s not found", name);
    end;
    let extension = sym.symbol-descriptor;
    if (extension.field-descriptor-proto-extendee ~= concat(".", message-name))
      parse-error-at(parser, token, "%s is not an extension of %s", name, message-name);
    end;
    extension
  else
    let token = expect-identifier(parser);
    let name = token.token-text;
    let fields = message.descriptor-proto-field | #[];
    find-element(fields, method (f) f.field-descriptor-proto-name = name end)
      // Groups are written with their type name.
      | find-element(fields,
                     method (f)
                       f.field-descriptor-proto-type == $type-group
                         & last-name-component(f.field-descriptor-proto-type-name) = name
                     end)
      | parse-error-at(parser, token, "message %s has no field named %s",
                       message-name, name)
  end
end function;

define function last-name-component (name :: <string>) => (last :: <string>)
  let dot = last-index-of(name, '.');
  iff(dot, copy-seq(name, start: dot + 1), name)
end function;

// Parse one value for `field` and write it, tag included.
define function parse-text-value
    (parser :: <parser>, pool :: <descriptor-pool>, file :: <file-descriptor-proto>,
     field :: <field-descriptor-proto>, out :: <wire-output>)
 => ()
  let type = field.field-descriptor-proto-type;
  let token = peek-token(parser);
  local method integer-value (min, max)
          let n = parse-int-literal(parser);
          if (n < min | n > max)
            parse-error-at(parser, token, "integer out of range for field %s",
                           field.field-descriptor-proto-name);
          end;
          n
        end,
        method float-value () => (d :: <double-float>)
          let negative? = accept(parser, "-");
          let token = consume-token(parser);
          let d = select (token by instance?)
                    <number-token> =>
                      let v = token.token-value;
                      iff(instance?(v, <float>), v, decimal-to-double(#f, v, 0));
                    <identifier-token> =>
                      select (as-lowercase(token.token-text) by \=)
                        "inf", "infinity" => $double-infinity;
                        "nan" => 0.0d0 / 0.0d0;
                        otherwise =>
                          parse-error-at(parser, token, "expected a number but got %s",
                                         token-description(token));
                      end;
                    otherwise =>
                      parse-error-at(parser, token, "expected a number but got %s",
                                     token-description(token));
                  end;
          iff(negative?, negative(d), d)
        end;
  select (type)
    $type-message, $type-group =>
      let closer = if (accept(parser, "{"))
                     "}"
                   else
                     expect-token(parser, "<");
                     ">"
                   end;
      let message = find-descriptor(pool, field.field-descriptor-proto-type-name);
      let sub = make(<wire-output>);
      parse-text-fields(parser, pool, file, message, sub, closer);
      write-submessage(out, field, wire-output-contents(sub));
    otherwise =>
      let value
        = select (type)
            $field-descriptor-proto-type-type-int32,
            $field-descriptor-proto-type-type-sint32,
            $field-descriptor-proto-type-type-sfixed32 =>
              integer-value($min-int32-value, $max-int32-value);
            $field-descriptor-proto-type-type-int64,
            $field-descriptor-proto-type-type-sint64,
            $field-descriptor-proto-type-type-sfixed64 =>
              integer-value($min-int64, $max-int64);
            $field-descriptor-proto-type-type-uint32,
            $field-descriptor-proto-type-type-fixed32 =>
              integer-value(0, $max-uint32);
            $field-descriptor-proto-type-type-uint64,
            $field-descriptor-proto-type-type-fixed64 =>
              integer-value(0, $max-uint64);
            $field-descriptor-proto-type-type-double =>
              float-value();
            $field-descriptor-proto-type-type-float =>
              as(<single-float>, float-value());
            $field-descriptor-proto-type-type-bool =>
              let token = consume-token(parser);
              select (token.token-text by \=)
                "true", "True", "t", "1" => #t;
                "false", "False", "f", "0" => #f;
                otherwise =>
                  parse-error-at(parser, token, "expected a bool but got %s",
                                 token-description(token));
              end;
            $field-descriptor-proto-type-type-string =>
              parse-string-literal(parser);
            $field-descriptor-proto-type-type-bytes =>
              as(<byte-vector>, parse-string-literal(parser));
            $type-enum =>
              let enum = find-descriptor(pool, field.field-descriptor-proto-type-name);
              if (instance?(token, <identifier-token>))
                consume-token(parser);
                let value = find-element(enum.enum-descriptor-proto-value,
                                         method (v)
                                           v.enum-value-descriptor-proto-name
                                             = token.token-text
                                         end)
                  | parse-error-at(parser, token, "enum %s has no value named %s",
                                   field.field-descriptor-proto-type-name,
                                   token.token-text);
                value.enum-value-descriptor-proto-number
              else
                integer-value($min-int32-value, $max-int32-value)
              end;
          end select;
      write-scalar-field(out, field, value);
  end select;
end function;


//
// Source retention
//

// protoc leaves options whose definition has [retention = RETENTION_SOURCE]
// out of the descriptors it writes. Return a copy of `file` without them.
define function strip-source-retention-options
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>)
 => (file :: <file-descriptor-proto>)
  let copy = copy-message(file);
  map-file-options(method (options, scope)
                     let (type-name) = options-type-info(options);
                     let type = find-descriptor(pool, type-name);
                     if (type)
                       let bytes = serialize-message(options, partial?: #t);
                       let stripped = strip-source-retention-fields(pool, bytes, type);
                       // protoc drops options left empty by stripping.
                       if (empty?(stripped) & ~empty?(bytes))
                         #f
                       else
                         parse-message(object-class(options), stripped, partial?: #t)
                       end
                     else
                       options
                     end
                   end,
                   pool, copy);
  copy
end function;

// Field 17 of FieldOptions is retention, and 2 is RETENTION_SOURCE. They're
// read from the encoded options because our generated FieldOptions class
// may predate the retention field.
define function source-retention? (field :: <field-descriptor-proto>) => (_ :: <bool>)
  let options = field.field-descriptor-proto-options;
  options
    & begin
        let in = make(<wire-input>, bytes: serialize-message(options, partial?: #t));
        block (return)
          iterate loop ()
            let (number, wire-type) = read-tag(in);
            if (number)
              if (number == 17 & wire-type == $wire-type-varint)
                return(read-varint(in) = 2)
              end;
              skip-field(in, number, wire-type);
              loop();
            end;
          end;
          #f
        end
      end
end function;

// The field of `type` (a message descriptor) numbered `number`, or an
// extension of `type` with that number.
define function find-field-or-extension
    (pool :: <descriptor-pool>, type :: <descriptor-proto>, number :: <int>)
 => (field :: false-or(<field-descriptor-proto>))
  find-element(type.descriptor-proto-field | #[],
               method (f) f.field-descriptor-proto-number == number end)
    | begin
        let extendee = concat(".", full-name(pool, type));
        block (return)
          for (sym in pool.pool-symbols)
            if (sym.symbol-kind == #"extension")
              let ext = sym.symbol-descriptor;
              if (ext.field-descriptor-proto-number == number
                    & ext.field-descriptor-proto-extendee = extendee)
                return(ext)
              end;
            end;
          end;
          #f
        end
      end
end function;

// Remove fields with source retention from the encoded message `bytes`,
// whose type is `type`, recursively.
define function strip-source-retention-fields
    (pool :: <descriptor-pool>, bytes :: <byte-vector>, type :: <descriptor-proto>)
 => (bytes :: <byte-vector>)
  let in = make(<wire-input>, bytes: bytes);
  let out = make(<wire-output>);
  iterate loop ()
    let start = in.wire-input-position;
    let (number, wire-type) = read-tag(in);
    if (number)
      let field = find-field-or-extension(pool, type, number);
      let value-start = in.wire-input-position;
      skip-field(in, number, wire-type);
      let value-end = in.wire-input-position;
      case
        field & source-retention?(field) =>
          #f;
        field & wire-type == $wire-type-len
          & field.field-descriptor-proto-type == $type-message =>
          let sub-type = find-descriptor(pool, field.field-descriptor-proto-type-name);
          let sub-in = make(<wire-input>, bytes: bytes, start: value-start);
          let len = read-length(sub-in);
          let contents = copy-seq(bytes, start: sub-in.wire-input-position,
                                  end: sub-in.wire-input-position + len);
          write-tag(out, number, wire-type);
          write-bytes-field(out, iff(sub-type,
                                     strip-source-retention-fields(pool, contents, sub-type),
                                     contents));
        otherwise =>
          write-bytes(out, copy-seq(bytes, start: start, end: value-end));
      end;
      loop();
    end;
  end;
  wire-output-contents(out)
end function;

// Parse "[domain/pkg.Message] { fields }" (the "[" not yet consumed) and
// write the fields of an Any (type_url = 1, value = 2) holding the encoded
// message. (Any has no extensions, so "[" always starts a type URL.)
define function parse-any-expansion
    (parser :: <parser>, pool :: <descriptor-pool>, file :: <file-descriptor-proto>,
     out :: <wire-output>)
 => ()
  expect-token(parser, "[");
  let token = peek-token(parser);
  let prefix = parse-dotted-name(parser);
  if (~accept(parser, "/"))
    parse-error-at(parser, token, "expected a type URL in Any expansion");
  end;
  let type-name = parse-dotted-name(parser);
  expect-token(parser, "]");
  let type = find-descriptor(pool, type-name);
  if (~type | ~instance?(type, <descriptor-proto>))
    parse-error-at(parser, token, "message type %s not found for Any", type-name);
  end;
  accept(parser, ":");
  let closer = if (accept(parser, "{"))
                 "}"
               else
                 expect-token(parser, "<");
                 ">"
               end;
  let sub = make(<wire-output>);
  parse-text-fields(parser, pool, file, type, sub, closer);
  write-tag(out, 1, $wire-type-len);
  write-string(out, concat(prefix, "/", type-name));
  write-tag(out, 2, $wire-type-len);
  write-bytes-field(out, wire-output-contents(sub));
end function;

// protoc parses options into messages, custom options included, and
// serializes them, so fields come out in field number order (repeated fields
// keeping their relative order) whatever order they were written in.
// Reorder the encoded message `bytes`, of type `type`, the same way,
// recursing into submessages.
define function canonicalize-fields
    (pool :: <descriptor-pool>, bytes :: <byte-vector>, type :: <descriptor-proto>)
 => (bytes :: <byte-vector>)
  let in = make(<wire-input>, bytes: bytes);
  // Maps field number to a vector of #[wire-type, start, value-start, value-end]
  // for each occurrence.
  let occurrences = make(<table>);
  iterate loop ()
    let start = in.wire-input-position;
    let (number, wire-type) = read-tag(in);
    if (number)
      let value-start = in.wire-input-position;
      skip-field(in, number, wire-type);
      let seen = element(occurrences, number, default: #f)
                   | (occurrences[number] := make(<vector*>));
      add!(seen, vector(wire-type, start, value-start, in.wire-input-position));
      loop();
    end;
  end;
  let message-set? = message-set-wire-format?(type);
  let out = make(<wire-output>);
  for (number in sort(key-sequence(occurrences)))
    let seen = occurrences[number];
    let field = find-field-or-extension(pool, type, number);
    let repeated? = field
      & field.field-descriptor-proto-label == $field-descriptor-proto-label-label-repeated;
    let sub-type = field
      & (field.field-descriptor-proto-type == $type-message
           | field.field-descriptor-proto-type == $type-group)
      & find-descriptor(pool, field.field-descriptor-proto-type-name);
    // The encoded contents of a message or group occurrence.
    local method contents (occurrence) => (contents :: <byte-vector>)
            let (wire-type, start, value-start, value-end) = apply(values, occurrence);
            if (wire-type == $wire-type-len)
              let sub-in = make(<wire-input>, bytes: bytes, start: value-start);
              let len = read-length(sub-in);
              copy-seq(bytes, start: sub-in.wire-input-position,
                       end: sub-in.wire-input-position + len)
            else
              // A group: the contents end just before the end-group tag.
              let end-tag = make(<wire-output>);
              write-tag(end-tag, number, $wire-type-egroup);
              copy-seq(bytes, start: value-start,
                       end: value-end - wire-output-contents(end-tag).size)
            end
          end,
          method write-message (contents :: <byte-vector>)
            let contents = canonicalize-fields(pool, contents, sub-type);
            if (field.field-descriptor-proto-type == $type-group)
              write-tag(out, number, $wire-type-sgroup);
              write-bytes(out, contents);
              write-tag(out, number, $wire-type-egroup);
            else
              write-tag(out, number, $wire-type-len);
              write-bytes-field(out, contents);
            end;
          end,
          method write-raw (occurrence)
            let (_, start, _, value-end) = apply(values, occurrence);
            write-bytes(out, copy-seq(bytes, start: start, end: value-end));
          end;
    case
      ~field =>
        do(write-raw, seen);
      message-set? & field.field-descriptor-proto-extendee & sub-type =>
        // MessageSet extensions are written as items:
        // group 1 { type_id (2) = number, message (3) = contents }
        let contents = canonicalize-fields(pool, apply(concat, map(contents, seen)),
                                           sub-type);
        write-tag(out, 1, $wire-type-sgroup);
        write-tag(out, 2, $wire-type-varint);
        write-varint(out, number);
        write-tag(out, 3, $wire-type-len);
        write-bytes-field(out, contents);
        write-tag(out, 1, $wire-type-egroup);
      sub-type & repeated? =>
        do(compose(write-message, contents), seen);
      sub-type =>
        // Occurrences of a singular message field are merged.
        write-message(apply(concat, map(contents, seen)));
      repeated? =>
        do(write-raw, seen);
      otherwise =>
        // The last value of a singular scalar field wins.
        write-raw(last(seen));
    end;
  end for;
  wire-output-contents(out)
end function;

// Whether `message` has option message_set_wire_format = true. Its options
// may not have been interpreted yet, if it is used in an option value in
// the same file.
define function message-set-wire-format? (message :: <descriptor-proto>) => (_ :: <bool>)
  let options = message.descriptor-proto-options;
  options
    & (options.message-options-message-set-wire-format
         | any?(method (option)
                  let parts = option.uninterpreted-option-name;
                  parts.size = 1
                    & ~parts[0].uninterpreted-option-name-part-is-extension
                    & parts[0].uninterpreted-option-name-part-name-part
                        = "message_set_wire_format"
                    & option.uninterpreted-option-identifier-value = "true"
                end,
                options.message-options-uninterpreted-option | #[]))
end function;
