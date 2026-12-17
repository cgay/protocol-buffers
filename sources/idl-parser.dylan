Module: protocol-buffers-impl
Synopsis: Parser for the .proto Interface Definition Language


// References used while writing this parser:
// * https://protobuf.dev/reference/protobuf/proto2-spec/
// * https://protobuf.dev/reference/protobuf/proto3-spec/
// * https://protobuf.com/docs/language-spec
// * protoc's own parser, src/google/protobuf/compiler/parser.cc
//
// The parser turns one .proto file into a FileDescriptorProto the same way
// protoc's parser does: type names are left as written (relative or
// qualified), named field types have only type_name set, and all options
// except the pseudo-options `default` and `json_name` are stored as
// uninterpreted_option. The descriptor pool (descriptor-pool.dylan) then
// resolves names, checks the result, and interprets the options.

define constant $max-field-number :: <int> = 536_870_911;
define constant $max-int32-value :: <int> = 2_147_483_647;
define constant $min-int32-value :: <int> = -2_147_483_648;

define class <parse-error> (<protocol-buffer-error>) end;

define function parse-error
    (format-string :: <string>, #rest args)
  signal(make(<parse-error>,
              format-string: format-string,
              format-arguments: args))
end function;

define class <parser> (<object>)
  // The lexer supplied to the parser should be configured to ignore whitespace and
  // comments. The only time the parser cares about comments is when creating descriptor
  // nodes, in order to associate comments with descriptors so they can be output by the
  // code generator. It does this by explicitly looking at the comments associated with
  // certain tokens. For example the parser associates <descriptor-proto>s with any
  // comments attached to the "message" token.
  constant slot %lexer :: <lexer>, required-init-keyword: lexer:;
  slot peeked-token :: false-or(<token>) = #f;

  // Maps AST nodes (<descriptor-proto> et al) to the tokens whose comments
  // should be attached to them. The comments are collected at the end (see
  // attached-comments) because end-of-line comments are only attached to a
  // token once the lexer reaches them.
  constant slot comment-tokens :: <object-table> = make(<object-table>);

  // "proto2", "proto3" or "editions". Files without a syntax statement are proto2.
  slot parser-syntax :: <string> = $syntax-proto2,
    init-keyword: syntax:;

  // For error messages.
  constant slot parser-file-name :: <string> = "<input>",
    init-keyword: file-name:;
end class;

define function proto3? (parser :: <parser>) => (_ :: <bool>)
  parser.parser-syntax = $syntax-proto3
end function;

// Signal a <parse-error> that includes the file name and the position of `token`.
define function parse-error-at
    (parser :: <parser>, token :: false-or(<token>), format-string :: <string>,
     #rest args)
  let location
    = if (token)
        sformat("%s:%d:%d: ", parser.parser-file-name, token.token-line,
                token.token-column)
      else
        sformat("%s: end of input: ", parser.parser-file-name)
      end;
  apply(parse-error, concat(location, format-string), args)
end function;

define function peek-token
    (parser :: <parser>) => (token :: false-or(<token>))
  parser.peeked-token
    | begin
        let token = read-token(parser.%lexer);
        while (instance?(token, <comment-token>)
                 | instance?(token, <whitespace-token>))
          token := read-token(parser.%lexer);
        end;
        parser.peeked-token := token // #f when at EOF
      end
end function;

define function consume-token
    (parser :: <parser>) => (token :: <token>)
  let token = parser.peeked-token
                | peek-token(parser)
                | parse-error-at(parser, #f, "unexpected end of input");
  parser.peeked-token := #f;
  // For side effect: read one more token so that the lexer attaches EOL comments to the
  // correct token. If we're consuming a statement terminator we want the comments to be
  // attached to the first token that started the line.
  peek-token(parser);
  token
end function;

// Is `token` the punctuation or identifier `text`? String literals never
// match because their text includes the quotes.
define inline function token-is? (token :: false-or(<token>), text :: <string>)
 => (_ :: <bool>)
  token & token.token-text = text & ~instance?(token, <string-token>)
end function;

define function looking-at? (parser :: <parser>, text :: <string>) => (_ :: <bool>)
  token-is?(peek-token(parser), text)
end function;

// Consume the next token if it is `text`.
define function accept (parser :: <parser>, text :: <string>) => (accepted? :: <bool>)
  if (looking-at?(parser, text))
    consume-token(parser);
    #t
  end
end function;

define generic expect-token
    (parser :: <parser>, token-specifier :: <object>) => (token :: <token>);

define method expect-token (parser :: <parser>, class :: <class>) => (token :: <token>)
  let token = peek-token(parser);
  if (~instance?(token, class))
    parse-error-at(parser, token, "expected %s but got %s",
                   select (class)
                     <identifier-token> => "an identifier";
                     <number-token> => "a number";
                     <string-token> => "a string";
                     otherwise => class;
                   end,
                   token-description(token));
  end;
  consume-token(parser)
end method;

define method expect-token (parser :: <parser>, text :: <string>) => (token :: <token>)
  expect-token(parser, list(text));
end method;

define method expect-token (parser :: <parser>, strings :: <seq>) => (token :: <token>)
  let token = peek-token(parser);
  if (~any?(curry(token-is?, token), strings))
    parse-error-at(parser, token, "expected %s but got %s",
                   join(strings, ", ",
                        key: method (s) sformat("%=", s) end,
                        conjunction: " or "),
                   token-description(token));
  end;
  consume-token(parser)
end method;

define function token-description (token :: false-or(<token>)) => (text :: <string>)
  if (token)
    sformat("%=", token.token-text)
  else
    "end of input"
  end
end function;

define function expect-identifier (parser :: <parser>) => (token :: <token>)
  expect-token(parser, <identifier-token>)
end function;

define function maybe-attach-comments-to
    (parser :: <parser>, descriptor :: <protocol-buffer-object>, token :: <token>)
  let tokens = element(parser.comment-tokens, descriptor, default: #f);
  if (tokens)
    add-new!(tokens, token);
  else
    parser.comment-tokens[descriptor] := vector*(token);
  end;
end function;

// Return a table mapping descriptors to sequences of <comment-token> that
// will be passed through to generated code.
define function parser-attached-comments (parser :: <parser>) => (comments :: <object-table>)
  let comments = make(<object-table>);
  for (tokens keyed-by descriptor in parser.comment-tokens)
    let all = reduce(method (all, token) concat(all, token.token-comments) end,
                     #[], tokens);
    if (~empty?(all))
      comments[descriptor] := all;
    end;
  end;
  comments
end function;

// Parse "a.b.c", or ".a.b.c" if `leading-dot?` is true and the name starts
// with a dot. Returns the name as written.
define function parse-dotted-name
    (parser :: <parser>, #key leading-dot? :: <bool>) => (name :: <string>)
  let absolute? = leading-dot? & accept(parser, ".");
  let parts = list(expect-identifier(parser).token-text);
  while (accept(parser, "."))
    parts := pair(expect-identifier(parser).token-text, parts);
  end;
  concat(iff(absolute?, ".", ""), join(reverse!(parts), "."))
end function;

// Parse one or more adjacent string literals and return their concatenated
// value.
define function parse-string-literal (parser :: <parser>) => (value :: <string>)
  let value = expect-token(parser, <string-token>).token-value;
  while (instance?(peek-token(parser), <string-token>))
    value := concat(value, consume-token(parser).token-value);
  end;
  value
end function;

define function integer-token? (token :: false-or(<token>)) => (_ :: <bool>)
  instance?(token, <number-token>) & ~instance?(token.token-value, <float>)
end function;

// Parse an integer, which may be preceded by "-" if `negative?` is true.
define function parse-int-literal
    (parser :: <parser>, #key negative-ok? :: <bool> = #t) => (n :: <big-int>)
  let negative? = negative-ok? & accept(parser, "-");
  let token = peek-token(parser);
  if (~integer-token?(token))
    parse-error-at(parser, token, "expected an integer but got %s",
                   token-description(token));
  end;
  consume-token(parser);
  iff(negative?, big--(0, token.token-value), token.token-value)
end function;

define function parse-int32
    (parser :: <parser>, what :: <string>) => (n :: <int>)
  let token = peek-token(parser);
  let n = parse-int-literal(parser);
  if (n < $min-int32-value | n > $max-int32-value)
    parse-error-at(parser, token, "%s out of range: %s", what, integer-to-decimal(n));
  end;
  n
end function;

define function parse-field-number (parser :: <parser>) => (n :: <int>)
  let token = peek-token(parser);
  let n = parse-int-literal(parser);
  if (n < 1 | n > $max-field-number)
    parse-error-at(parser, token, "field numbers must be in the range 1-%d: %s",
                   $max-field-number, integer-to-decimal(n));
  end;
  n
end function;

define function parse-file
    (file :: <file-locator>, #key name :: false-or(<string>))
 => (descriptor :: <file-descriptor-proto>, comments :: <table>)
  with-open-file (in-stream = file, direction: #"input")
    parse-file-stream(in-stream, name | as(<string>, file));
  end
end function;

// Separated out for use by tests and the descriptor pool. `name` becomes the
// file descriptor's name.
define function parse-file-stream
    (stream :: <stream>, name :: <string>)
 => (descriptor :: <file-descriptor-proto>, comments :: <table>)
  let descriptor = make(<file-descriptor-proto>, name: name);
  let lexer = make(<lexer>, stream: stream, whitespace?: #f, file: name);
  let parser = make(<parser>, lexer: lexer, file-name: name);
  parse-file-descriptor(parser, descriptor);
  values(descriptor, parser-attached-comments(parser))
end function;

// Fills in the slots of `file` based on the parse, but the
// file-descriptor-proto-name slot is the responsibility of the caller.
define function parse-file-descriptor
    (parser :: <parser>, file :: <file-descriptor-proto>) => ()
  if (looking-at?(parser, "syntax"))
    let token = consume-token(parser);
    maybe-attach-comments-to(parser, file, token);
    expect-token(parser, "=");
    let syntax-token = peek-token(parser);
    let syntax = parse-string-literal(parser);
    if (~member?(syntax, list($syntax-proto2, $syntax-proto3), test: \=))
      parse-error-at(parser, syntax-token, "unrecognized syntax identifier %=; this parser"
                       " supports \"proto2\" and \"proto3\"", syntax);
    end;
    parser.parser-syntax := syntax;
    expect-token(parser, ";");
  elseif (looking-at?(parser, "edition"))
    parse-error-at(parser, peek-token(parser), "editions are not yet supported");
  end;
  // protoc only records the syntax for proto3 (and editions) files.
  if (proto3?(parser))
    file.file-descriptor-proto-syntax := $syntax-proto3;
  end;
  let package-seen? = #f;
  while (peek-token(parser))
    let token = consume-token(parser);
    select (token.token-text by \=)
      "package" =>
        package-seen?
          & parse-error-at(parser, token, "multiple package definitions");
        package-seen? := #t;
        // TODO: Attaching package comments to the file isn't quite right because they
        // should be output next to the module definition.
        maybe-attach-comments-to(parser, file, token);
        file.file-descriptor-proto-package := parse-dotted-name(parser);
        expect-token(parser, ";");
      "import" =>
        parse-import(parser, file);
      "option" =>
        maybe-attach-comments-to(parser, file, token); // not quite right
        let options = file.file-descriptor-proto-options | make(<file-options>);
        file.file-descriptor-proto-options := options;
        add-file-options-uninterpreted-option(options, parse-option-statement(parser));
      "message" =>
        add-file-descriptor-proto-message-type(file, parse-message-decl(parser, token));
      "enum" =>
        add-file-descriptor-proto-enum-type(file, parse-enum(parser, token));
      "service" =>
        add-file-descriptor-proto-service(file, parse-service(parser, token));
      "extend" =>
        parse-extend(parser, token,
                     curry(add-file-descriptor-proto-extension, file),
                     curry(add-file-descriptor-proto-message-type, file));
      ";" =>
        #f;                     // empty statement
      otherwise =>
        parse-error-at(parser, token, "expected a top-level statement but got %s",
                       token-description(token));
    end select;
  end while;
  if (proto3?(parser))
    do(add-synthetic-oneofs, file.file-descriptor-proto-message-type | #[]);
  end;
end function;

// Each proto3 optional field gets its own oneof, named after the field with
// a leading underscore, after all the real oneofs, as protoc does.
define function add-synthetic-oneofs (message :: <descriptor-proto>) => ()
  let names = make(<string-table>);
  for (field in message.descriptor-proto-field | #[])
    names[field.field-descriptor-proto-name] := #t;
  end;
  for (oneof in message.descriptor-proto-oneof-decl | #[])
    names[oneof.oneof-descriptor-proto-name] := #t;
  end;
  for (field in message.descriptor-proto-field | #[])
    if (field.field-descriptor-proto-proto3-optional)
      let name = field.field-descriptor-proto-name;
      if (empty?(name) | name[0] ~== '_')
        name := concat("_", name);
      end;
      while (element(names, name, default: #f))
        name := concat("X", name);
      end;
      names[name] := #t;
      field.field-descriptor-proto-oneof-index
        := size(message.descriptor-proto-oneof-decl | #[]);
      add-descriptor-proto-oneof-decl(message, make(<oneof-descriptor-proto>, name: name));
    end;
  end;
  do(add-synthetic-oneofs, message.descriptor-proto-nested-type | #[]);
end function;

// "import" has been consumed.
define function parse-import
    (parser :: <parser>, file :: <file-descriptor-proto>) => ()
  let kind = (accept(parser, "public") & #"public")
               | (accept(parser, "weak") & #"weak");
  let name = parse-string-literal(parser);
  expect-token(parser, ";");
  let index = size(file.file-descriptor-proto-dependency | #[]);
  add-file-descriptor-proto-dependency(file, name);
  select (kind)
    #"public" => add-file-descriptor-proto-public-dependency(file, index);
    #"weak"   => add-file-descriptor-proto-weak-dependency(file, index);
    otherwise => #f;
  end;
end function;

//
// Options
//

// "option" has been consumed. Parse "name = value;".
define function parse-option-statement
    (parser :: <parser>) => (option :: <uninterpreted-option>)
  let option = parse-option-assignment(parser);
  expect-token(parser, ";");
  option
end function;

// Parse "name = value" into an <uninterpreted-option>.
define function parse-option-assignment
    (parser :: <parser>) => (option :: <uninterpreted-option>)
  let name = parse-uninterpreted-option-name(parser);
  expect-token(parser, "=");
  let option = make(<uninterpreted-option>, name: name);
  parse-option-value(parser, option);
  option
end function;

// Parse an option name into a sequence of NamePart objects. Some examples of
// valid names:
//
//   - foo
//   - foo.(.a.fully.qualified.extension).bar
//   - (my.extension).field
//
// BNF: OptionName = ( SimpleName | ExtensionName ) [ dot OptionName ] .
define function parse-uninterpreted-option-name
    (parser :: <parser>) => (name-parts :: <vector*>)
  let parts = make(<vector*>);
  iterate loop ()
    let (name, extension?)
      = if (accept(parser, "("))
          let name = parse-dotted-name(parser, leading-dot?: #t);
          expect-token(parser, ")");
          values(name, #t)
        else
          values(expect-identifier(parser).token-text, #f)
        end;
    add!(parts, make(<uninterpreted-option-name-part>,
                     name-part: name,
                     is-extension: extension?));
    if (accept(parser, "."))
      loop()
    end;
  end iterate;
  parts
end function;

// Parse an option value into `option`, as protoc does: identifiers, positive
// and negative integers, floats, strings, and aggregate values in braces
// (stored as text, to be parsed later when the option's type is known).
define function parse-option-value
    (parser :: <parser>, option :: <uninterpreted-option>) => ()
  let negative? = accept(parser, "-");
  let token = peek-token(parser);
  case
    token-is?(token, "{") & ~negative? =>
      consume-token(parser);
      option.uninterpreted-option-aggregate-value := parse-aggregate-text(parser);
    instance?(token, <string-token>) & ~negative? =>
      option.uninterpreted-option-string-value
        := as(<byte-vector>, parse-string-literal(parser));
    instance?(token, <number-token>) =>
      consume-token(parser);
      let value = token.token-value;
      case
        instance?(value, <float>) =>
          option.uninterpreted-option-double-value
            := iff(negative?, negative(value), value);
        negative? =>
          if (value > big-+($max-int64, 1))
            parse-error-at(parser, token, "integer out of range: -%s", token.token-text);
          end;
          option.uninterpreted-option-negative-int-value := big--(0, value);
        otherwise =>
          if (value > $max-uint64)
            parse-error-at(parser, token, "integer out of range: %s", token.token-text);
          end;
          option.uninterpreted-option-positive-int-value := value;
      end;
    instance?(token, <identifier-token>) =>
      consume-token(parser);
      let text = token.token-text;
      if (negative?)
        select (text by \=)
          "inf" => option.uninterpreted-option-double-value := negative($double-infinity);
          "nan" => option.uninterpreted-option-double-value := 0.0d0 / 0.0d0;
          otherwise =>
            parse-error-at(parser, token, "identifier after '-' must be inf or nan: %s",
                           token-description(token));
        end;
      else
        option.uninterpreted-option-identifier-value := text;
      end;
    otherwise =>
      parse-error-at(parser, token, "expected an option value but got %s",
                     token-description(token));
  end case;
end function;

// The opening "{" has been consumed. Consume through the matching "}" and
// return the text in between, tokens separated by spaces, as protoc does.
define function parse-aggregate-text (parser :: <parser>) => (text :: <string>)
  let texts = make(<vector*>);
  iterate loop (depth = 1)
    let token = consume-token(parser);
    select (token.token-text by \=)
      "{" =>
        add!(texts, token.token-text);
        loop(depth + 1);
      "}" =>
        if (depth > 1)
          add!(texts, token.token-text);
          loop(depth - 1)
        end;
      otherwise =>
        add!(texts, token.token-text);
        loop(depth);
    end;
  end;
  join(texts, " ")
end function;

// Parse "[name = value, ...]" after the "[" has been consumed, adding each
// option to the options object made by `make-options` (which is only called
// if there is a non-pseudo option). Returns the options object, or #f.
define function parse-compact-options
    (parser :: <parser>, options, add-option :: <function>,
     #key pseudo-option :: false-or(<function>))
 => (options)
  iterate loop ()
    let token = peek-token(parser);
    if (~(pseudo-option & pseudo-option(token)))
      add-option(parse-option-assignment(parser));
    end;
    if (accept(parser, ","))
      loop()
    end;
  end;
  expect-token(parser, "]");
  options
end function;

//
// Messages
//

// The "message" token has just been consumed, at file level or nested in another message.
define function parse-message-decl
    (parser :: <parser>, message-token :: <token>) => (message :: <descriptor-proto>)
  let name = expect-identifier(parser).token-text;
  let message = make(<descriptor-proto>, name: name);
  maybe-attach-comments-to(parser, message, message-token);
  expect-token(parser, "{");
  parse-message-body(parser, message);
  message
end function;

// The "{" has been consumed. Parse message elements through the closing "}".
define function parse-message-body
    (parser :: <parser>, message :: <descriptor-proto>) => ()
  iterate loop ()
    let token = peek-token(parser)
      | parse-error-at(parser, #f, "missing '}' at end of message %s",
                       message.descriptor-proto-name);
    select (token.token-text by \=)
      "}" =>
        consume-token(parser);
      ";" =>
        consume-token(parser);
        loop();
      "message" =>
        consume-token(parser);
        add-descriptor-proto-nested-type(message, parse-message-decl(parser, token));
        loop();
      "enum" =>
        consume-token(parser);
        add-descriptor-proto-enum-type(message, parse-enum(parser, token));
        loop();
      "extensions" =>
        consume-token(parser);
        parse-extensions(parser, message);
        loop();
      "reserved" =>
        consume-token(parser);
        parse-message-reserved(parser, message);
        loop();
      "extend" =>
        consume-token(parser);
        parse-extend(parser, token,
                     curry(add-descriptor-proto-extension, message),
                     curry(add-descriptor-proto-nested-type, message));
        loop();
      "option" =>
        consume-token(parser);
        let options = message.descriptor-proto-options | make(<message-options>);
        message.descriptor-proto-options := options;
        add-message-options-uninterpreted-option(options, parse-option-statement(parser));
        loop();
      "oneof" =>
        consume-token(parser);
        parse-oneof(parser, message, token);
        loop();
      otherwise =>
        add-descriptor-proto-field
          (message, parse-field(parser, curry(add-descriptor-proto-nested-type, message)));
        loop();
    end select;
  end iterate;
end function;

// "extend" has been consumed. Parse "Extendee { fields }", calling
// `add-field` for each extension field and `add-nested-type` for groups.
define function parse-extend
    (parser :: <parser>, extend-token :: <token>, add-field :: <function>,
     add-nested-type :: <function>) => ()
  let extendee = parse-dotted-name(parser, leading-dot?: #t);
  expect-token(parser, "{");
  iterate loop ()
    if (accept(parser, "}"))
      #f
    elseif (accept(parser, ";"))
      loop()
    else
      let field = parse-field(parser, add-nested-type);
      field.field-descriptor-proto-extendee := extendee;
      add-field(field);
      loop()
    end;
  end;
end function;

define constant $scalar-types
  = vector(#("double", 1), #("float", 2), #("int64", 3), #("uint64", 4), #("int32", 5),
           #("fixed64", 6), #("fixed32", 7), #("bool", 8), #("string", 9),
           #("bytes", 12), #("uint32", 13), #("sfixed32", 15), #("sfixed64", 16),
           #("sint32", 17), #("sint64", 18));

// Return the FieldDescriptorProto.Type for a scalar type name, or #f.
define function scalar-type (name :: <string>) => (type :: false-or(<field-descriptor-proto-type>))
  let entry = find-element($scalar-types, method (e) e.head = name end);
  entry & enum-value-to-enum(<field-descriptor-proto-type>, entry.tail.head)
end function;

define function label-for (text :: <string>) => (label :: false-or(<field-descriptor-proto-label>))
  select (text by \=)
    "optional" => $field-descriptor-proto-label-label-optional;
    "required" => $field-descriptor-proto-label-label-required;
    "repeated" => $field-descriptor-proto-label-label-repeated;
    otherwise  => #f;
  end
end function;

// Parse a field, group, or map field, in a message, extend block, or oneof.
// `add-nested-type` is called with the message generated for a group or map
// field. In a oneof, `oneof-index` is the index of the oneof.
define function parse-field
    (parser :: <parser>, add-nested-type :: <function>,
     #key oneof-index :: false-or(<int>))
 => (field :: <field-descriptor-proto>)
  let first-token = peek-token(parser);
  let label-text = first-token.token-text;
  let label = ~oneof-index & label-for(label-text);
  if (label)
    consume-token(parser);
    if (oneof-index)
      parse-error-at(parser, first-token, "fields in oneofs must not have labels");
    end;
    if (label == $field-descriptor-proto-label-label-required & proto3?(parser))
      parse-error-at(parser, first-token, "required fields are not allowed in proto3");
    end;
  end;
  let field = make(<field-descriptor-proto>);
  maybe-attach-comments-to(parser, field, first-token);
  if (oneof-index)
    field.field-descriptor-proto-oneof-index := oneof-index;
  end;
  if (proto3?(parser) & label == $field-descriptor-proto-label-label-optional)
    field.field-descriptor-proto-proto3-optional := #t;
  end;
  field.field-descriptor-proto-label
    := label | $field-descriptor-proto-label-label-optional;
  let type-token = peek-token(parser);
  let type-text = parse-dotted-name(parser, leading-dot?: #t);
  case
    type-text = "map" & looking-at?(parser, "<") =>
      if (label)
        parse-error-at(parser, first-token, "map fields cannot have labels");
      end;
      parse-map-field(parser, field, add-nested-type);
    type-text = "group" & instance?(peek-token(parser), <identifier-token>) =>
      if (proto3?(parser))
        parse-error-at(parser, type-token, "groups are not supported in proto3");
      end;
      if (~label & ~oneof-index)
        parse-error-at(parser, type-token, "expected 'required', 'optional' or 'repeated'");
      end;
      parse-group-field(parser, field, add-nested-type);
    otherwise =>
      if (~label & ~oneof-index & ~proto3?(parser))
        parse-error-at(parser, first-token,
                       "expected 'required', 'optional' or 'repeated' but got %s",
                       token-description(first-token));
      end;
      let type = scalar-type(type-text);
      if (type)
        field.field-descriptor-proto-type := type;
      else
        field.field-descriptor-proto-type-name := type-text;
      end;
      parse-field-rest(parser, field, type-text);
      expect-token(parser, ";");
  end case;
  field
end function;

// Parse "name = number [options]" for an ordinary field (not a group or map).
define function parse-field-rest
    (parser :: <parser>, field :: <field-descriptor-proto>, type-text :: <string>) => ()
  let name-token = expect-identifier(parser);
  field.field-descriptor-proto-name := name-token.token-text;
  expect-token(parser, "=");
  field.field-descriptor-proto-number := parse-field-number(parser);
  if (accept(parser, "["))
    parse-field-options(parser, field, type-text);
  end;
end function;

// "[" has been consumed. Parse field options, including the pseudo-options
// `default` and `json_name`, through the closing "]".
define function parse-field-options
    (parser :: <parser>, field :: <field-descriptor-proto>, type-text :: <string>) => ()
  local method options () => (options :: <field-options>)
          field.field-descriptor-proto-options
            | (field.field-descriptor-proto-options := make(<field-options>))
        end,
        method pseudo-option (token) => (handled? :: <bool>)
          select (token.token-text by \=)
            "default" =>
              consume-token(parser);
              expect-token(parser, "=");
              if (field.field-descriptor-proto-default-value)
                parse-error-at(parser, token, "default value specified more than once");
              end;
              field.field-descriptor-proto-default-value
                := parse-default-value(parser, field, type-text, token);
              #t;
            "json_name" =>
              consume-token(parser);
              expect-token(parser, "=");
              if (field.field-descriptor-proto-json-name)
                parse-error-at(parser, token, "json_name specified more than once");
              end;
              if (field.field-descriptor-proto-extendee)
                parse-error-at(parser, token, "json_name is not allowed on extensions");
              end;
              field.field-descriptor-proto-json-name := parse-string-literal(parser);
              #t;
            otherwise =>
              #f;
          end
        end;
  parse-compact-options(parser, #f,
                        method (option)
                          add-field-options-uninterpreted-option(options(), option)
                        end,
                        pseudo-option: pseudo-option);
end function;

// Parse a [default = ...] value as protoc's parser does, returning the text
// to store in default_value. For named types (presumably enums) we can't
// know the type yet, so an identifier is required.
define function parse-default-value
    (parser :: <parser>, field :: <field-descriptor-proto>, type-text :: <string>,
     default-token :: <token>)
 => (text :: <string>)
  if (proto3?(parser))
    parse-error-at(parser, default-token, "explicit default values are not allowed in proto3");
  end;
  if (field.field-descriptor-proto-label == $field-descriptor-proto-label-label-repeated)
    parse-error-at(parser, default-token, "repeated fields can't have default values");
  end;
  let token = peek-token(parser);
  select (type-text by \=)
    "int32", "sint32", "sfixed32", "int64", "sint64", "sfixed64" =>
      let n = parse-int-literal(parser);
      let (min, max) = iff(member?(type-text, #("int32", "sint32", "sfixed32"), test: \=),
                           values($min-int32-value, $max-int32-value),
                           values($min-int64, $max-int64));
      if (n < min | n > max)
        parse-error-at(parser, token, "default value out of range: %s", integer-to-decimal(n));
      end;
      integer-to-decimal(n);
    "uint32", "fixed32", "uint64", "fixed64" =>
      if (looking-at?(parser, "-"))
        parse-error-at(parser, token, "unsigned field can't have a negative default value");
      end;
      let n = parse-int-literal(parser, negative-ok?: #f);
      let max = iff(member?(type-text, #("uint32", "fixed32"), test: \=),
                    $max-uint32, $max-uint64);
      if (n > max)
        parse-error-at(parser, token, "default value out of range: %s", integer-to-decimal(n));
      end;
      integer-to-decimal(n);
    "float", "double" =>
      let sign = iff(accept(parser, "-"), "-", "");
      let token = consume-token(parser);
      select (token by instance?)
        <number-token> =>
          let value = token.token-value;
          let d = if (instance?(value, <float>))
                    value
                  else
                    decimal-to-double(#f, value, 0)
                  end;
          concat(sign, simple-dtoa(d));
        <identifier-token> =>
          if (~member?(token.token-text, #("inf", "nan"), test: \=))
            parse-error-at(parser, token, "expected a number but got %s",
                           token-description(token));
          end;
          concat(sign, token.token-text);
        otherwise =>
          parse-error-at(parser, token, "expected a number but got %s",
                         token-description(token));
      end;
    "bool" =>
      let token = expect-token(parser, #("true", "false"));
      token.token-text;
    "string" =>
      parse-string-literal(parser);
    "bytes" =>
      c-escape(parse-string-literal(parser));
    "group" =>
      parse-error-at(parser, token, "groups can't have default values");
    otherwise =>
      if (~instance?(token, <identifier-token>))
        parse-error-at(parser, token, "default value for an enum field must be an identifier");
      end;
      consume-token(parser).token-text;
  end select
end function;

// Escape `s` as protoc's CEscape does: \n, \r, \t, \", \', \\ and octal
// escapes for other non-printable bytes.
define function c-escape (s :: <string>) => (escaped :: <string>)
  with-output-to-string (out)
    for (ch in s)
      let code = as(<int>, ch);
      select (ch)
        '\n' => write(out, "\\n");
        '\r' => write(out, "\\r");
        '\t' => write(out, "\\t");
        '"'  => write(out, "\\\"");
        '\'' => write(out, "\\'");
        '\\' => write(out, "\\\\");
        otherwise =>
          if (code < 32 | code >= 127)
            write-element(out, '\\');
            write-element(out, as(<char>, as(<int>, '0') + logand(ash(code, -6), 7)));
            write-element(out, as(<char>, as(<int>, '0') + logand(ash(code, -3), 7)));
            write-element(out, as(<char>, as(<int>, '0') + logand(code, 7)));
          else
            write-element(out, ch);
          end;
      end;
    end;
  end
end function;

// Undo c-escape (and the other C escapes protoc accepts).
define function c-unescape (s :: <string>) => (unescaped :: <string>)
  with-output-to-string (out)
    let i = 0;
    let len = s.size;
    while (i < len)
      let ch = s[i];
      i := i + 1;
      if (ch ~== '\\' | i >= len)
        write-element(out, ch);
      else
        let ch = s[i];
        i := i + 1;
        select (ch)
          'n' => write-element(out, '\n');
          'r' => write-element(out, '\r');
          't' => write-element(out, '\t');
          'a' => write-element(out, '\a');
          'b' => write-element(out, '\b');
          'f' => write-element(out, '\f');
          'v' => write-element(out, '\<0b>');
          'x', 'X' =>
            let code = 0;
            let n = 0;
            while (n < 2 & i < len & hexadecimal-digit?(s[i]))
              code := code * 16 + hex-value(s[i]);
              i := i + 1;
              n := n + 1;
            end;
            write-element(out, as(<char>, code));
          otherwise =>
            if (octal-digit?(ch))
              let code = as(<int>, ch) - as(<int>, '0');
              let n = 1;
              while (n < 3 & i < len & octal-digit?(s[i]))
                code := code * 8 + (as(<int>, s[i]) - as(<int>, '0'));
                i := i + 1;
                n := n + 1;
              end;
              write-element(out, as(<char>, logand(code, #xFF)));
            else
              write-element(out, ch);   // \\ \' \" \?
            end;
        end select;
      end if;
    end while;
  end
end function;

// "map" has been consumed and "<" is next. Parse
// "<KeyType, ValueType> name = number [options];" and generate the map entry
// message the way protoc does.
define function parse-map-field
    (parser :: <parser>, field :: <field-descriptor-proto>, add-nested-type :: <function>)
 => ()
  expect-token(parser, "<");
  let key-token = peek-token(parser);
  let key-type = parse-dotted-name(parser, leading-dot?: #t);
  expect-token(parser, ",");
  let value-type = parse-dotted-name(parser, leading-dot?: #t);
  expect-token(parser, ">");
  if (~member?(key-type, #("int32", "int64", "uint32", "uint64", "sint32", "sint64",
                           "fixed32", "fixed64", "sfixed32", "sfixed64", "bool",
                           "string"),
               test: \=))
    parse-error-at(parser, key-token, "invalid map key type: %s", key-type);
  end;
  field.field-descriptor-proto-label := $field-descriptor-proto-label-label-repeated;
  parse-field-rest(parser, field, "map");
  expect-token(parser, ";");
  let entry-name = map-entry-name(field.field-descriptor-proto-name);
  field.field-descriptor-proto-type-name := entry-name;
  local method entry-field (name, number, type-text)
          let f = make(<field-descriptor-proto>,
                       name: name,
                       number: number,
                       label: $field-descriptor-proto-label-label-optional,
                       json-name: name);
          let type = scalar-type(type-text);
          if (type)
            f.field-descriptor-proto-type := type;
          else
            f.field-descriptor-proto-type-name := type-text;
          end;
          f
        end;
  let entry = make(<descriptor-proto>,
                   name: entry-name,
                   field: as(<vector*>,
                             vector(entry-field("key", 1, key-type),
                                    entry-field("value", 2, value-type))),
                   options: make(<message-options>, map-entry: #t));
  // The value field inherits enforce_utf8 and similar options in protoc, but
  // those aren't in our descriptor.proto.
  add-nested-type(entry);
end function;

// "foo_bar" => "FooBarEntry"
define function map-entry-name (field-name :: <string>) => (name :: <string>)
  with-output-to-string (out)
    let cap-next? = #t;
    for (ch in field-name)
      case
        ch == '_' =>
          cap-next? := #t;
        cap-next? =>
          write-element(out, as-uppercase(ch));
          cap-next? := #f;
        otherwise =>
          write-element(out, ch);
      end;
    end;
    write(out, "Entry");
  end
end function;

// "group" has been consumed. Parse "Name = number [options] { body }".
define function parse-group-field
    (parser :: <parser>, field :: <field-descriptor-proto>, add-nested-type :: <function>)
 => ()
  let name-token = expect-identifier(parser);
  let name = name-token.token-text;
  if (~uppercase?(name[0]))
    parse-error-at(parser, name-token, "group names must start with a capital letter");
  end;
  field.field-descriptor-proto-name := as-lowercase(name);
  field.field-descriptor-proto-type := $field-descriptor-proto-type-type-group;
  field.field-descriptor-proto-type-name := name;
  expect-token(parser, "=");
  field.field-descriptor-proto-number := parse-field-number(parser);
  if (accept(parser, "["))
    parse-field-options(parser, field, "group");
  end;
  let group = make(<descriptor-proto>, name: name);
  maybe-attach-comments-to(parser, group, name-token);
  expect-token(parser, "{");
  parse-message-body(parser, group);
  add-nested-type(group);
end function;

// The "oneof" token has just been consumed. `message` is the containing message.
define function parse-oneof
    (parser :: <parser>, message :: <descriptor-proto>, oneof-token :: <token>)
 => ()
  let name = expect-identifier(parser).token-text;
  let oneof = make(<oneof-descriptor-proto>, name: name);
  maybe-attach-comments-to(parser, oneof, oneof-token);
  let oneof-index = size(message.descriptor-proto-oneof-decl | #[]);
  add-descriptor-proto-oneof-decl(message, oneof);
  expect-token(parser, "{");
  iterate loop (field-count = 0)
    let token = peek-token(parser)
      | parse-error-at(parser, #f, "missing '}' at end of oneof %s", name);
    select (token.token-text by \=)
      "}" =>
        consume-token(parser);
        if (field-count == 0)
          parse-error-at(parser, oneof-token, "oneof must have at least one field");
        end;
      ";" =>
        consume-token(parser);
        loop(field-count);
      "option" =>
        consume-token(parser);
        let options = oneof.oneof-descriptor-proto-options | make(<oneof-options>);
        oneof.oneof-descriptor-proto-options := options;
        add-oneof-options-uninterpreted-option(options, parse-option-statement(parser));
        loop(field-count);
      otherwise =>
        if (label-for(token.token-text))
          parse-error-at(parser, token, "fields in oneofs must not have labels");
        end;
        add-descriptor-proto-field
          (message, parse-field(parser, curry(add-descriptor-proto-nested-type, message),
                                oneof-index: oneof-index));
        loop(field-count + 1);
    end select;
  end iterate;
end function;

// Parse ranges for "extensions" and "reserved": "1, 5 to 10, 20 to max".
// Calls `add-range` with the start and (inclusive) end of each range.
define function parse-ranges
    (parser :: <parser>, max :: <int>, add-range :: <function>,
     #key negative-ok? :: <bool>, what :: <string> = "field number")
 => ()
  iterate loop ()
    let token = peek-token(parser);
    if (~integer-token?(token) & ~(negative-ok? & token-is?(token, "-")))
      parse-error-at(parser, token, "expected %s %s but got %s",
                     iff(member?(what[0], "aeiou"), "an", "a"),
                     what, token-description(token));
    end;
    let start = parse-int-literal(parser, negative-ok?: negative-ok?);
    let end-token = #f;
    let end-value
      = if (accept(parser, "to"))
          end-token := peek-token(parser);
          if (accept(parser, "max"))
            max
          else
            parse-int-literal(parser, negative-ok?: negative-ok?)
          end
        else
          start
        end;
    let min = iff(negative-ok?, $min-int32-value, 1);
    if (start < min | start > max)
      parse-error-at(parser, token, "%s must be in the range %d-%d: %s",
                     what, min, max, integer-to-decimal(start));
    end;
    if (end-value < start | end-value > max)
      parse-error-at(parser, end-token, "invalid range end: %s",
                     integer-to-decimal(end-value));
    end;
    add-range(start, end-value);
    if (accept(parser, ","))
      loop()
    end;
  end iterate;
end function;

// "extensions" has been consumed.
// Example: extensions 10 to 20, 50 to 100, 20000 to max [options];
define function parse-extensions
    (parser :: <parser>, message :: <descriptor-proto>) => ()
  let ranges = make(<vector*>);
  // "max" depends on message_set_wire_format, which isn't known until options
  // are interpreted; the pool adjusts it.
  parse-ranges(parser, $max-field-number,
               method (start, end-value)
                 let range = make(<descriptor-proto-extension-range>,
                                  start: start, end: end-value + 1);
                 add!(ranges, range);
                 add-descriptor-proto-extension-range(message, range);
               end,
               what: "extension number");
  if (accept(parser, "["))
    let options = make(<extension-range-options>);
    parse-compact-options(parser, options,
                          curry(add-extension-range-options-uninterpreted-option, options));
    // protoc gives each range in the statement a copy of the options.
    for (range in ranges, i from 0)
      range.descriptor-proto-extension-range-options
        := iff(i == 0, options, copy-message(options));
    end;
  end;
  expect-token(parser, ";");
end function;

// "reserved" has been consumed in a message. Either field numbers and ranges,
// or field names.
define function parse-message-reserved
    (parser :: <parser>, message :: <descriptor-proto>) => ()
  if (instance?(peek-token(parser), <string-token>))
    parse-reserved-names(parser, curry(add-descriptor-proto-reserved-name, message));
  else
    parse-ranges(parser, $max-field-number,
                 method (start, end-value)
                   add-descriptor-proto-reserved-range
                     (message, make(<descriptor-proto-reserved-range>,
                                    start: start, end: end-value + 1));
                 end);
  end;
  expect-token(parser, ";");
end function;

define function parse-reserved-names
    (parser :: <parser>, add-name :: <function>) => ()
  iterate loop ()
    let token = peek-token(parser);
    let name = parse-string-literal(parser);
    if (empty?(name)
          | ~(alphabetic?(name[0]) | name[0] == '_')
          | ~every?(method (c) alphanumeric?(c) | c == '_' end, name))
      parse-error-at(parser, token, "reserved name is not a valid identifier: %=", name);
    end;
    add-name(name);
    if (accept(parser, ","))
      loop()
    end;
  end;
end function;

//
// Enums
//

// The "enum" token has just been consumed, at file level or nested in a message.
define function parse-enum
    (parser :: <parser>, enum-token :: <token>) => (enum :: <enum-descriptor-proto>)
  let name = expect-identifier(parser).token-text;
  let enum = make(<enum-descriptor-proto>, name: name);
  maybe-attach-comments-to(parser, enum, enum-token);
  expect-token(parser, "{");
  iterate loop ()
    let token = peek-token(parser)
      | parse-error-at(parser, #f, "missing '}' at end of enum %s", name);
    select (token.token-text by \=)
      "}" =>
        consume-token(parser);
      ";" =>
        consume-token(parser);
        loop();
      "option" =>
        consume-token(parser);
        let options = enum.enum-descriptor-proto-options | make(<enum-options>);
        enum.enum-descriptor-proto-options := options;
        add-enum-options-uninterpreted-option(options, parse-option-statement(parser));
        loop();
      "reserved" =>
        consume-token(parser);
        if (instance?(peek-token(parser), <string-token>))
          parse-reserved-names(parser, curry(add-enum-descriptor-proto-reserved-name, enum));
        else
          parse-ranges(parser, $max-int32-value,
                       method (start, end-value)
                         // Enum reserved ranges are inclusive.
                         add-enum-descriptor-proto-reserved-range
                           (enum, make(<enum-descriptor-proto-enum-reserved-range>,
                                       start: start, end: end-value));
                       end,
                       negative-ok?: #t,
                       what: "enum value");
        end;
        expect-token(parser, ";");
        loop();
      otherwise =>
        add-enum-descriptor-proto-value(enum, parse-enum-value(parser));
        loop();
    end select;
  end iterate;
  if (empty?(enum.enum-descriptor-proto-value | #[]))
    parse-error-at(parser, enum-token, "enum %s must have at least one value", name);
  end;
  enum
end function;

// Parse "NAME = VALUE [ options ];" in an enum.
define function parse-enum-value
    (parser :: <parser>) => (value :: <enum-value-descriptor-proto>)
  let name-token = expect-identifier(parser);
  expect-token(parser, "=");
  let number = parse-int32(parser, "enum value");
  let value = make(<enum-value-descriptor-proto>,
                   name: name-token.token-text,
                   number: number);
  maybe-attach-comments-to(parser, value, name-token);
  if (accept(parser, "["))
    let options = make(<enum-value-options>);
    value.enum-value-descriptor-proto-options := options;
    parse-compact-options(parser, options,
                          curry(add-enum-value-options-uninterpreted-option, options));
  end;
  expect-token(parser, ";");
  value
end function;

//
// Services
//

// "service" has been consumed.
define function parse-service
    (parser :: <parser>, service-token :: <token>) => (service :: <service-descriptor-proto>)
  let name = expect-identifier(parser).token-text;
  let service = make(<service-descriptor-proto>, name: name);
  maybe-attach-comments-to(parser, service, service-token);
  expect-token(parser, "{");
  iterate loop ()
    let token = consume-token(parser);
    select (token.token-text by \=)
      "}" =>
        #f;
      ";" =>
        loop();
      "option" =>
        let options = service.service-descriptor-proto-options | make(<service-options>);
        service.service-descriptor-proto-options := options;
        add-service-options-uninterpreted-option(options, parse-option-statement(parser));
        loop();
      "rpc" =>
        add-service-descriptor-proto-method(service, parse-method(parser, token));
        loop();
      otherwise =>
        parse-error-at(parser, token, "expected 'rpc' or 'option' in service but got %s",
                       token-description(token));
    end select;
  end iterate;
  service
end function;

// "rpc" has been consumed. Parse
// "Name (stream Input) returns (stream Output) { options } " or ";".
define function parse-method
    (parser :: <parser>, rpc-token :: <token>) => (meth :: <method-descriptor-proto>)
  let name = expect-identifier(parser).token-text;
  let meth = make(<method-descriptor-proto>, name: name);
  maybe-attach-comments-to(parser, meth, rpc-token);
  local method parse-type () => (type :: <string>, stream? :: <bool>)
         block (return)
          expect-token(parser, "(");
          // "stream" is only a keyword if a type name follows it.
          let stream? = #f;
          if (looking-at?(parser, "stream"))
            consume-token(parser);
            if (looking-at?(parser, ")"))
              // A message type named "stream".
              expect-token(parser, ")");
              return("stream", #f);
            end;
            stream? := #t;
          end;
          let type = parse-dotted-name(parser, leading-dot?: #t);
          expect-token(parser, ")");
          values(type, stream?)
         end block
        end;
  let (input, client-streaming?) = parse-type();
  meth.method-descriptor-proto-input-type := input;
  if (client-streaming?)
    meth.method-descriptor-proto-client-streaming := #t;
  end;
  expect-token(parser, "returns");
  let (output, server-streaming?) = parse-type();
  meth.method-descriptor-proto-output-type := output;
  if (server-streaming?)
    meth.method-descriptor-proto-server-streaming := #t;
  end;
  if (accept(parser, "{"))
    iterate loop ()
      let token = consume-token(parser);
      select (token.token-text by \=)
        "}" => #f;
        ";" => loop();
        "option" =>
          let options = meth.method-descriptor-proto-options | make(<method-options>);
          meth.method-descriptor-proto-options := options;
          add-method-options-uninterpreted-option(options, parse-option-statement(parser));
          loop();
        otherwise =>
          parse-error-at(parser, token, "expected 'option' in rpc body but got %s",
                         token-description(token));
      end;
    end;
    accept(parser, ";");
  else
    expect-token(parser, ";");
  end;
  meth
end function;
