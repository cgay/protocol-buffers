Module: protocol-buffers-impl
Synopsis: Load .proto files with their imports and link them.

// A <descriptor-pool> holds a set of linked FileDescriptorProtos, like
// protoc's DescriptorPool. Loading a file parses it, loads its imports
// (searching the pool's import path, then the built-in well-known files),
// and then links it:
//
// * registers every named element in a symbol table,
// * resolves type names, extendees and method types to fully qualified
//   names (".pkg.Msg") and sets each field's type,
// * normalizes default values and sets json_name,
// * interprets options (see options.dylan), and
// * checks for errors such as duplicate names or field numbers.
//
// The result is meant to be identical to what protoc writes with
// --descriptor_set_out.

define class <descriptor-error> (<protocol-buffer-error>) end;

define function descriptor-error
    (file :: false-or(<file-descriptor-proto>), format-string :: <string>, #rest args)
  signal(make(<descriptor-error>,
              format-string: concat("%s: ", format-string),
              format-arguments: concat(vector(iff(file,
                                                  file.file-descriptor-proto-name,
                                                  "<pool>")),
                                       args)))
end function;

define class <descriptor-pool> (<object>)
  // Directories to search for imported files, as <directory-locator>s.
  slot pool-import-path :: <vector*> = make(<vector*>);
  // Whether to fall back to the built-in copies of the well-known files
  // (google/protobuf/*.proto) when they aren't on the import path.
  constant slot pool-use-builtins? :: <bool> = #t,
    init-keyword: use-builtins?:;
  // File name => <file-descriptor-proto>, for linked files.
  constant slot pool-files :: <string-table> = make(<string-table>);
  // Linked files in the order they were linked; dependencies come first.
  constant slot pool-file-order :: <vector*> = make(<vector*>);
  // Fully qualified name (without leading dot) => <pool-symbol>.
  constant slot pool-symbols :: <string-table> = make(<string-table>);
  // Descriptor => fully qualified name.
  constant slot pool-full-names :: <object-table> = make(<object-table>);
  // Descriptor => file that defines it.
  constant slot pool-defining-file :: <object-table> = make(<object-table>);
  // File => files whose symbols it may use: itself, its imports, and their
  // public imports, recursively.
  constant slot pool-visible-files :: <object-table> = make(<object-table>);
  // Descriptor => comment tokens, from the parser.
  constant slot pool-comments :: <object-table> = make(<object-table>);
  // Names of files being loaded, to detect import cycles.
  slot pool-loading :: <list> = #();
end class;

define method initialize
    (pool :: <descriptor-pool>, #key import-path = #[]) => ()
  next-method();
  for (dir in import-path)
    add-import-directory(pool, dir);
  end;
end method;

define function add-import-directory
    (pool :: <descriptor-pool>, dir) => ()
  add-new!(pool.pool-import-path, as(<directory-locator>, dir), test: \=);
end function;

define class <pool-symbol> (<object>)
  // #"package", #"message", #"enum", #"enum-value", #"field", #"extension",
  // #"oneof", #"service" or #"method".
  constant slot symbol-kind :: <symbol>, required-init-keyword: kind:;
  constant slot symbol-full-name :: <string>, required-init-keyword: full-name:;
  // #f for packages.
  constant slot symbol-descriptor, required-init-keyword: descriptor:;
  // The defining file. Packages can be defined by several files.
  constant slot symbol-files :: <vector*>, required-init-keyword: files:;
  // A field's message, or an enum value's enum.
end class;

define function aggregate-symbol? (sym :: <pool-symbol>) => (_ :: <bool>)
  member?(sym.symbol-kind, #(#"package", #"message", #"enum", #"service"))
end function;

define function type-symbol? (sym :: <pool-symbol>) => (_ :: <bool>)
  member?(sym.symbol-kind, #(#"message", #"enum"))
end function;

// The fully qualified name of `descriptor`, without a leading dot.
define function full-name
    (pool :: <descriptor-pool>, descriptor) => (name :: <string>)
  element(pool.pool-full-names, descriptor, default: #f)
    | pb-error("%= is not in the descriptor pool", descriptor)
end function;

// Exported
//
// Find a message, enum, field, service, etc. by its fully qualified name, with
// or without a leading dot. Returns #f if there is no such descriptor.
define function find-descriptor
    (pool :: <descriptor-pool>, name :: <string>)
 => (descriptor :: false-or(<protocol-buffer-message>))
  let sym = find-symbol(pool, name);
  sym & sym.symbol-descriptor
end function;

define function find-symbol
    (pool :: <descriptor-pool>, name :: <string>) => (sym :: false-or(<pool-symbol>))
  let name = iff(~empty?(name) & name[0] == '.', copy-seq(name, start: 1), name);
  element(pool.pool-symbols, name, default: #f)
end function;

define function qualify (scope :: <string>, name :: <string>) => (full-name :: <string>)
  iff(empty?(scope), name, concat(scope, ".", name))
end function;

define function file-syntax (file :: <file-descriptor-proto>) => (syntax :: <string>)
  file.file-descriptor-proto-syntax | $syntax-proto2
end function;

//
// Loading files
//

// Exported
//
// Load the file with import name `name` (for example "foo/bar.proto") and
// everything it imports, and link them. Returns the linked file. Loading a
// file that's already in the pool just returns it.
define function load-file
    (pool :: <descriptor-pool>, name :: <string>) => (file :: <file-descriptor-proto>)
  element(pool.pool-files, name, default: #f)
    | begin
        let (stream, path) = open-proto-file(pool, name);
        let (file, comments)
          = block ()
              parse-file-stream(stream, name)
            cleanup
              close(stream);
            end;
        add-file(pool, file, comments: comments)
      end
end function;

// Exported
//
// Load a .proto file given its path in the file system. If it is inside a
// directory on the import path its import name is relative to that
// directory; otherwise its directory is added to the import path and its
// import name is just the file name.
define function load-file-path
    (pool :: <descriptor-pool>, path) => (file :: <file-descriptor-proto>)
  let path = simplify-locator(merge-locators(as(<file-locator>, path), working-directory()));
  let path-string = as(<string>, path);
  let name
    = block (return)
        for (dir in pool.pool-import-path)
          let dir-string
            = as(<string>, simplify-locator(merge-locators(dir, working-directory())));
          if (starts-with?(path-string, dir-string))
            return(copy-seq(path-string, start: dir-string.size))
          end;
        end;
        // Search the file's own directory first, as for an import.
        let import-path = vector*(locator-directory(path));
        do(curry(add!, import-path), pool.pool-import-path);
        pool.pool-import-path := import-path;
        locator-name(path)
      end;
  load-file(pool, name)
end function;

// Find `name` on the import path or among the built-in files and return an
// open input stream on it.
define function open-proto-file
    (pool :: <descriptor-pool>, name :: <string>)
 => (stream :: <stream>, path :: false-or(<string>))
  block (return)
    for (dir in pool.pool-import-path)
      let path = concat(as(<string>, dir), name);
      if (file-exists?(path))
        return(make(<file-stream>, locator: path, direction: #"input"), path);
      end;
    end;
    let text = pool.pool-use-builtins?
                 & element($well-known-protos, name, default: #f);
    if (text)
      return(make(<string-stream>, contents: text, direction: #"input"), #f);
    end;
    descriptor-error(#f, "file %= not found (import path: %s)", name,
                     join(map(curry(as, <string>), pool.pool-import-path), ", "));
  end
end function;

// Exported
//
// Add an already-parsed (unlinked) file to the pool: load its imports and
// link it. `comments` is the comment table returned by the parser.
define function add-file
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>,
     #key comments :: false-or(<table>))
 => (file :: <file-descriptor-proto>)
  let name = file.file-descriptor-proto-name;
  if (element(pool.pool-files, name, default: #f))
    descriptor-error(file, "a file with this name is already in the pool");
  end;
  if (member?(name, pool.pool-loading, test: \=))
    descriptor-error(file, "import cycle: %s",
                     join(reverse(pair(name, pool.pool-loading)), " -> "));
  end;
  pool.pool-loading := pair(name, pool.pool-loading);
  block ()
    for (dep in file.file-descriptor-proto-dependency | #[])
      if (dep = name)
        descriptor-error(file, "a file can't import itself");
      end;
      load-file(pool, dep);
    end;
  cleanup
    pool.pool-loading := pool.pool-loading.tail;
  end;
  if (comments)
    for (tokens keyed-by descriptor in comments)
      pool.pool-comments[descriptor] := tokens;
    end;
  end;
  link-file(pool, file);
  pool.pool-files[name] := file;
  add!(pool.pool-file-order, file);
  file
end function;

// Exported
//
// Return a FileDescriptorSet with `files` and everything they import, in
// dependency order, like protoc --include_imports --descriptor_set_out.
// Return a FileDescriptorSet containing `files` and everything they import,
// in dependency order, as protoc --include_imports writes it. Unless
// `retain-options?` is true, options with source retention are removed, as
// protoc does unless given --retain_options.
define function file-descriptor-set
    (pool :: <descriptor-pool>, files :: <seq>, #key retain-options? :: <bool>)
 => (set :: <file-descriptor-set>)
  let result = make(<vector*>);
  local method add (file)
          if (~member?(file, result))
            for (dep in file.file-descriptor-proto-dependency | #[])
              add(pool.pool-files[dep]);
            end;
            add!(result, file);
          end;
        end;
  do(add, files);
  make(<file-descriptor-set>,
       file: if (retain-options?)
               result
             else
               map-as(<vector*>,
                      curry(strip-source-retention-options, pool),
                      result)
             end)
end function;

//
// Linking
//

define function link-file
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>) => ()
  ensure-descriptor-proto-loaded(pool, file);
  compute-visible-files(pool, file);
  register-file-symbols(pool, file);
  resolve-file-names(pool, file);
  interpret-file-options(pool, file);
  check-file(pool, file);
end function;

// Option interpretation needs google/protobuf/descriptor.proto. Load it
// unless `file` is (a copy of) descriptor.proto itself.
define function ensure-descriptor-proto-loaded
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>) => ()
  let defines-options?
    = file.file-descriptor-proto-package = "google.protobuf"
        & any?(method (m) m.descriptor-proto-name = "FileOptions" end,
               file.file-descriptor-proto-message-type | #[]);
  if (~defines-options? & ~find-symbol(pool, "google.protobuf.FileOptions"))
    load-file(pool, "google/protobuf/descriptor.proto");
  end;
end function;

define function compute-visible-files
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>) => ()
  let visible = make(<vector*>);
  add!(visible, file);
  local method add-public-closure (dep :: <file-descriptor-proto>)
          if (~member?(dep, visible))
            add!(visible, dep);
            let deps = dep.file-descriptor-proto-dependency | #[];
            for (index in dep.file-descriptor-proto-public-dependency | #[])
              add-public-closure(pool.pool-files[deps[index]]);
            end;
          end;
        end;
  for (dep in file.file-descriptor-proto-dependency | #[])
    add-public-closure(pool.pool-files[dep]);
  end;
  pool.pool-visible-files[file] := visible;
end function;

define function add-symbol
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>, kind :: <symbol>,
     name :: <string>, descriptor)
 => ()
  let existing = element(pool.pool-symbols, name, default: #f);
  case
    ~existing =>
      pool.pool-symbols[name]
        := make(<pool-symbol>, kind: kind, full-name: name, descriptor: descriptor,
                files: vector*(file));
    kind == #"package" & existing.symbol-kind == #"package" =>
      add-new!(existing.symbol-files, file);
    otherwise =>
      let other-file = existing.symbol-files[0];
      if (kind == #"enum-value" & existing.symbol-kind == #"enum-value")
        descriptor-error(file, "%= is already defined. Note that enum values use C++ scoping"
                           " rules, meaning that enum values are siblings of their type, not"
                           " children of it.", name);
      elseif (other-file == file)
        descriptor-error(file, "%= is already defined", name);
      else
        descriptor-error(file, "%= is already defined in file %=",
                         name, other-file.file-descriptor-proto-name);
      end;
  end case;
  if (descriptor)
    pool.pool-full-names[descriptor] := name;
    pool.pool-defining-file[descriptor] := file;
  end;
end function;

define function vector* (#rest elements) => (v :: <vector*>)
  let v = make(<vector*>);
  for (e in elements) add!(v, e) end;
  v
end function;

define function register-file-symbols
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>) => ()
  let package = file.file-descriptor-proto-package | "";
  if (~empty?(package))
    let parts = split(package, '.');
    for (i from 1 to parts.size)
      add-symbol(pool, file, #"package", join(copy-seq(parts, end: i), "."), #f);
    end;
  end;
  for (message in file.file-descriptor-proto-message-type | #[])
    register-message(pool, file, message, package);
  end;
  for (enum in file.file-descriptor-proto-enum-type | #[])
    register-enum(pool, file, enum, package);
  end;
  for (extension in file.file-descriptor-proto-extension | #[])
    add-symbol(pool, file, #"extension",
               qualify(package, extension.field-descriptor-proto-name), extension);
  end;
  for (service in file.file-descriptor-proto-service | #[])
    let service-name = qualify(package, service.service-descriptor-proto-name);
    add-symbol(pool, file, #"service", service-name, service);
    for (meth in service.service-descriptor-proto-method | #[])
      add-symbol(pool, file, #"method",
                 qualify(service-name, meth.method-descriptor-proto-name), meth);
    end;
  end;
end function;

define function register-message
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>,
     message :: <descriptor-proto>, scope :: <string>)
 => ()
  let name = qualify(scope, message.descriptor-proto-name);
  add-symbol(pool, file, #"message", name, message);
  for (field in message.descriptor-proto-field | #[])
    add-symbol(pool, file, #"field", qualify(name, field.field-descriptor-proto-name), field);
  end;
  for (oneof in message.descriptor-proto-oneof-decl | #[])
    add-symbol(pool, file, #"oneof", qualify(name, oneof.oneof-descriptor-proto-name), oneof);
  end;
  for (nested in message.descriptor-proto-nested-type | #[])
    register-message(pool, file, nested, name);
  end;
  for (enum in message.descriptor-proto-enum-type | #[])
    register-enum(pool, file, enum, name);
  end;
  for (extension in message.descriptor-proto-extension | #[])
    add-symbol(pool, file, #"extension",
               qualify(name, extension.field-descriptor-proto-name), extension);
  end;
end function;

define function register-enum
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>,
     enum :: <enum-descriptor-proto>, scope :: <string>)
 => ()
  add-symbol(pool, file, #"enum", qualify(scope, enum.enum-descriptor-proto-name), enum);
  // Enum values are siblings of their enum, as in C++.
  for (value in enum.enum-descriptor-proto-value | #[])
    add-symbol(pool, file, #"enum-value",
               qualify(scope, value.enum-value-descriptor-proto-name), value);
  end;
end function;

// Look up `name` the way protoc does, from the scope `relative-to` (the full
// name of the element that refers to it). Names with a leading dot are
// absolute. Otherwise the first component of the name is looked up in each
// enclosing scope, innermost first, and the rest of the name is resolved
// from there. Only symbols defined in files visible from `file` are found.
define function lookup-symbol
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>, name :: <string>,
     relative-to :: <string>, #key types-only? :: <bool>)
 => (sym :: false-or(<pool-symbol>))
  if (~empty?(name) & name[0] == '.')
    visible-symbol(pool, file, copy-seq(name, start: 1))
  else
    let dot = position(name, '.');
    let first-part = iff(dot, copy-seq(name, end: dot), name);
    iterate loop (scope = relative-to)
      let dot = last-index-of(scope, '.');
      if (~dot)
        visible-symbol(pool, file, name)
      else
        let scope = copy-seq(scope, end: dot);
        let sym = visible-symbol(pool, file, qualify(scope, first-part));
        case
          ~sym =>
            loop(scope);
          first-part.size < name.size =>
            if (aggregate-symbol?(sym))
              visible-symbol(pool, file, qualify(scope, name))
            else
              loop(scope)
            end;
          types-only? & ~type-symbol?(sym) =>
            loop(scope);
          otherwise =>
            sym;
        end
      end
    end
  end
end function;

define function last-index-of (s :: <string>, ch :: <char>) => (pos :: false-or(<int>))
  block (return)
    for (i from s.size - 1 to 0 by -1)
      if (s[i] == ch) return(i) end;
    end;
    #f
  end
end function;

// The symbol named `name` if it is defined in a file visible from `file`.
define function visible-symbol
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>, name :: <string>)
 => (sym :: false-or(<pool-symbol>))
  let sym = element(pool.pool-symbols, name, default: #f);
  let visible = pool.pool-visible-files[file];
  sym & any?(rcurry(member?, visible), sym.symbol-files) & sym
end function;

define constant $type-message = $field-descriptor-proto-type-type-message;
define constant $type-group = $field-descriptor-proto-type-type-group;
define constant $type-enum = $field-descriptor-proto-type-type-enum;

// Call `f(field, scope-name)` for every field and extension in `file`, where
// scope-name is the full name of the field's message, or the package.
define function do-file-fields
    (f :: <function>, pool :: <descriptor-pool>, file :: <file-descriptor-proto>) => ()
  let package = file.file-descriptor-proto-package | "";
  local method do-message (message :: <descriptor-proto>, scope :: <string>)
          let name = qualify(scope, message.descriptor-proto-name);
          for (field in message.descriptor-proto-field | #[])
            f(field, name);
          end;
          for (extension in message.descriptor-proto-extension | #[])
            f(extension, name);
          end;
          for (nested in message.descriptor-proto-nested-type | #[])
            do-message(nested, name);
          end;
        end;
  for (message in file.file-descriptor-proto-message-type | #[])
    do-message(message, package);
  end;
  for (extension in file.file-descriptor-proto-extension | #[])
    f(extension, package);
  end;
end function;

// Call `f(message)` for every message in `file`, nested ones included.
define function do-file-messages
    (f :: <function>, file :: <file-descriptor-proto>) => ()
  local method do-message (message :: <descriptor-proto>)
          f(message);
          do(do-message, message.descriptor-proto-nested-type | #[]);
        end;
  do(do-message, file.file-descriptor-proto-message-type | #[]);
end function;

// Call `f(enum, scope)` for every enum in `file`, nested ones included,
// where scope is the full name of the enclosing message, or the package.
define function do-file-enums
    (f :: <function>, file :: <file-descriptor-proto>) => ()
  local method do-message (message :: <descriptor-proto>, scope :: <string>)
          let name = qualify(scope, message.descriptor-proto-name);
          for (enum in message.descriptor-proto-enum-type | #[])
            f(enum, name);
          end;
          for (nested in message.descriptor-proto-nested-type | #[])
            do-message(nested, name);
          end;
        end;
  let package = file.file-descriptor-proto-package | "";
  for (enum in file.file-descriptor-proto-enum-type | #[])
    f(enum, package);
  end;
  for (message in file.file-descriptor-proto-message-type | #[])
    do-message(message, package);
  end;
end function;

define function resolve-file-names
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>) => ()
  do-file-fields(method (field, scope)
                   resolve-field(pool, file, field, scope)
                 end,
                 pool, file);
  for (service in file.file-descriptor-proto-service | #[])
    for (meth in service.service-descriptor-proto-method | #[])
      let relative-to = full-name(pool, meth);
      local method resolve-message-type (name)
              let sym = lookup-symbol(pool, file, name, relative-to);
              if (~sym)
                descriptor-error(file, "%= is not defined", name);
              elseif (sym.symbol-kind ~== #"message")
                descriptor-error(file, "%= is not a message type", name);
              end;
              concat(".", sym.symbol-full-name)
            end;
      meth.method-descriptor-proto-input-type
        := resolve-message-type(meth.method-descriptor-proto-input-type);
      meth.method-descriptor-proto-output-type
        := resolve-message-type(meth.method-descriptor-proto-output-type);
    end;
  end;
end function;

define function resolve-field
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>,
     field :: <field-descriptor-proto>, scope :: <string>)
 => ()
  let relative-to = qualify(scope, field.field-descriptor-proto-name);
  let type-name = field.field-descriptor-proto-type-name;
  if (type-name)
    let sym = lookup-symbol(pool, file, type-name, relative-to, types-only?: #t)
      | descriptor-error(file, "%= is not defined (in field %s)", type-name, relative-to);
    select (sym.symbol-kind)
      #"message" =>
        if (field.field-descriptor-proto-type ~== $type-group)
          field.field-descriptor-proto-type := $type-message;
        end;
      #"enum" =>
        if (field.field-descriptor-proto-type == $type-group)
          descriptor-error(file, "%= is not a message type", type-name);
        end;
        field.field-descriptor-proto-type := $type-enum;
      otherwise =>
        descriptor-error(file, "%= is not a type", type-name);
    end;
    field.field-descriptor-proto-type-name := concat(".", sym.symbol-full-name);
  end;
  let extendee = field.field-descriptor-proto-extendee;
  if (extendee)
    let sym = lookup-symbol(pool, file, extendee, relative-to)
      | descriptor-error(file, "%= is not defined", extendee);
    if (sym.symbol-kind ~== #"message")
      descriptor-error(file, "%= is not a message type", extendee);
    end;
    field.field-descriptor-proto-extendee := concat(".", sym.symbol-full-name);
  end;
  if (~field.field-descriptor-proto-json-name)
    field.field-descriptor-proto-json-name := json-name(field.field-descriptor-proto-name);
  end;
  let default = field.field-descriptor-proto-default-value;
  if (default)
    field.field-descriptor-proto-default-value
      := normalize-default-value(pool, file, field, default);
  end;
end function;

// "foo_bar_baz" => "fooBarBaz"
define function json-name (name :: <string>) => (json-name :: <string>)
  with-output-to-string (out)
    let capitalize? = #f;
    for (ch in name)
      case
        ch == '_' =>
          capitalize? := #t;
        capitalize? =>
          write-element(out, as-uppercase(ch));
          capitalize? := #f;
        otherwise =>
          write-element(out, ch);
      end;
    end;
  end
end function;

// The parser stores default values as protoc's parser does; protoc's
// descriptor set output has them in a canonical form.
define function normalize-default-value
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>,
     field :: <field-descriptor-proto>, text :: <string>)
 => (text :: <string>)
  let type = field.field-descriptor-proto-type;
  local method parse-double () => (d :: <double-float>)
          let negative? = text[0] == '-';
          let digits = iff(negative?, copy-seq(text, start: 1), text);
          let d = select (digits by \=)
                    "inf" => $double-infinity;
                    "nan" => 0.0d0 / 0.0d0;
                    otherwise => decimal-text-to-double(digits);
                  end;
          iff(negative?, negative(d), d)
        end;
  select (type)
    $field-descriptor-proto-type-type-float =>
      simple-ftoa(as(<single-float>, parse-double()));
    $field-descriptor-proto-type-type-double =>
      simple-dtoa(parse-double());
    $field-descriptor-proto-type-type-bytes =>
      c-escape(c-unescape(text));
    $field-descriptor-proto-type-type-string,
    $field-descriptor-proto-type-type-bool =>
      text;
    $type-enum =>
      let enum = find-descriptor(pool, field.field-descriptor-proto-type-name);
      if (~find-element(enum.enum-descriptor-proto-value,
                        method (v) v.enum-value-descriptor-proto-name = text end))
        descriptor-error(file, "enum type %s has no value named %s for field %s",
                         field.field-descriptor-proto-type-name, text,
                         field.field-descriptor-proto-name);
      end;
      text;
    $type-message, $type-group =>
      descriptor-error(file, "messages can't have default values (field %s)",
                       field.field-descriptor-proto-name);
    otherwise =>
      // Integers: "-0" => "0", etc.
      let negative? = text[0] == '-';
      let n = 0;
      for (i from iff(negative?, 1, 0) below text.size)
        n := big-+(big-*(n, 10), as(<int>, text[i]) - as(<int>, '0'));
      end;
      integer-to-decimal(iff(negative?, big--(0, n), n));
  end select
end function;

//
// Checks
//

define function check-file
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>) => ()
  let proto3? = file-syntax(file) = $syntax-proto3;
  do-file-messages(curry(check-message, pool, file, proto3?), file);
  do-file-enums(curry(check-enum, pool, file, proto3?), file);
  do-file-fields(method (field, scope)
                   let extendee = field.field-descriptor-proto-extendee;
                   if (extendee)
                     check-extension(pool, file, field, extendee);
                   end;
                 end,
                 pool, file);
end function;

define function check-message
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>, proto3? :: <bool>,
     message :: <descriptor-proto>)
 => ()
  let name = full-name(pool, message);
  let message-set? = begin
                       let options = message.descriptor-proto-options;
                       options & options.message-options-message-set-wire-format
                     end;
  // "extensions N to max" means the maximum for this kind of message.
  if (message-set?)
    for (range in message.descriptor-proto-extension-range | #[])
      if (range.descriptor-proto-extension-range-end = $max-field-number + 1)
        range.descriptor-proto-extension-range-end := $max-int32-value;
      end;
    end;
  end;
  let numbers = make(<table>);
  for (field in message.descriptor-proto-field | #[])
    let number = field.field-descriptor-proto-number;
    let field-name = field.field-descriptor-proto-name;
    let other = element(numbers, number, default: #f);
    if (other)
      descriptor-error(file, "field number %d has already been used in %s by field %s",
                       number, name, other);
    end;
    numbers[number] := field-name;
    if (number >= 19000 & number <= 19999)
      descriptor-error(file, "field numbers 19000 through 19999 are reserved for the"
                         " protocol buffer library implementation (field %s.%s)",
                       name, field-name);
    end;
    for (range in message.descriptor-proto-reserved-range | #[])
      if (number >= range.descriptor-proto-reserved-range-start
            & number < range.descriptor-proto-reserved-range-end)
        descriptor-error(file, "field %s.%s uses reserved number %d", name, field-name, number);
      end;
    end;
    for (range in message.descriptor-proto-extension-range | #[])
      if (number >= range.descriptor-proto-extension-range-start
            & number < range.descriptor-proto-extension-range-end)
        descriptor-error(file, "field %s.%s: number %d is in an extension range",
                         name, field-name, number);
      end;
    end;
    if (member?(field-name, message.descriptor-proto-reserved-name | #[], test: \=))
      descriptor-error(file, "field name %s in %s is reserved", field-name, name);
    end;
    if (proto3?)
      if (field.field-descriptor-proto-type == $type-enum
            & ~field.field-descriptor-proto-proto3-optional
            & field.field-descriptor-proto-label ~== $field-descriptor-proto-label-label-repeated)
        let enum-file = pool.pool-defining-file[find-descriptor
                                                 (pool, field.field-descriptor-proto-type-name)];
        if (file-syntax(enum-file) ~= $syntax-proto3)
          descriptor-error(file, "enum %s is not a proto3 enum, but is used in proto3"
                             " message %s", field.field-descriptor-proto-type-name, name);
        end;
      end;
    end;
  end for;
  // Reserved and extension ranges may not overlap.
  let ranges = concat(map(method (r)
                            pair(r.descriptor-proto-reserved-range-start,
                                 r.descriptor-proto-reserved-range-end)
                          end,
                          message.descriptor-proto-reserved-range | #[]),
                      map(method (r)
                            pair(r.descriptor-proto-extension-range-start,
                                 r.descriptor-proto-extension-range-end)
                          end,
                          message.descriptor-proto-extension-range | #[]));
  for (r1 in ranges, i from 0)
    for (j from i + 1 below ranges.size)
      let r2 = ranges[j];
      if (r1.head < r2.tail & r2.head < r1.tail)
        descriptor-error(file, "in %s, range %d to %d overlaps range %d to %d",
                         name, r1.head, r1.tail - 1, r2.head, r2.tail - 1);
      end;
    end;
  end;
  if (proto3? & ~empty?(message.descriptor-proto-extension-range | #[]))
    descriptor-error(file, "extension ranges are not allowed in proto3 (message %s)", name);
  end;
end function;

define function check-enum
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>, proto3? :: <bool>,
     enum :: <enum-descriptor-proto>, scope :: <string>)
 => ()
  let name = full-name(pool, enum);
  let values = enum.enum-descriptor-proto-value;
  if (proto3? & values[0].enum-value-descriptor-proto-number ~= 0)
    descriptor-error(file, "the first enum value must be zero for proto3 (enum %s)", name);
  end;
  let allow-alias? = begin
                       let options = enum.enum-descriptor-proto-options;
                       options & options.enum-options-allow-alias
                     end;
  let numbers = make(<table>);
  let aliased? = #f;
  for (value in values)
    let number = value.enum-value-descriptor-proto-number;
    let value-name = value.enum-value-descriptor-proto-name;
    let other = element(numbers, number, default: #f);
    if (other)
      aliased? := #t;
      if (~allow-alias?)
        descriptor-error(file, "%s uses the same enum value as %s. If this is intended,"
                           " set 'option allow_alias = true;' on the enum definition.",
                         value-name, other);
      end;
    end;
    numbers[number] := value-name;
    for (range in enum.enum-descriptor-proto-reserved-range | #[])
      if (number >= range.enum-descriptor-proto-enum-reserved-range-start
            & number <= range.enum-descriptor-proto-enum-reserved-range-end)
        descriptor-error(file, "enum value %s uses reserved number %d", value-name, number);
      end;
    end;
    if (member?(value-name, enum.enum-descriptor-proto-reserved-name | #[], test: \=))
      descriptor-error(file, "enum value %s in %s is reserved", value-name, name);
    end;
  end for;
  if (allow-alias? & ~aliased?)
    descriptor-error(file, "%s: allow_alias is set but no enum values share a number."
                       " Remove allow_alias.", name);
  end;
end function;

define function check-extension
    (pool :: <descriptor-pool>, file :: <file-descriptor-proto>,
     extension :: <field-descriptor-proto>, extendee :: <string>)
 => ()
  let message = find-descriptor(pool, extendee);
  let number = extension.field-descriptor-proto-number;
  if (~any?(method (range)
              number >= range.descriptor-proto-extension-range-start
                & number < range.descriptor-proto-extension-range-end
            end,
            message.descriptor-proto-extension-range | #[]))
    descriptor-error(file, "%s does not declare %d as an extension number (extension %s)",
                     extendee, number, extension.field-descriptor-proto-name);
  end;
end function;
