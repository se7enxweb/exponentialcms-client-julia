#!/usr/bin/env python3
"""Generates the Julia client from one of the kernel's contracts.

Reads schema/exponential-$CONTRACT.openapi.json (OpenAPI 3.1; CONTRACT=core|extended, default core) and writes
src/generated.jl: the schema hash, a mutable struct for every object schema of the contract (snake_case fields, read
from and written to JSON with StructTypes by their wire names; the struct of a request body leaves out the fields
that are nothing), every operation as data (its HTTP method, its path, its parameters, its request body, the type of
its answer) and two functions per operation
(name and name_response) that src/ExponentialCMS.jl runs. Never edit the generated file: change this generator and
run scripts/generate.sh.

A construct of the contract this generator does not know is an error, never a guess: when the kernel's contract
starts using one, CI fails here and the generator learns it in the same pull request.
"""
import json
import os
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
# CONTRACT=core|extended picks the document, as in scripts/sync-contract.sh (default core)
CONTRACT = os.environ.get("CONTRACT", "core")
if CONTRACT not in ("core", "extended"):
    print(f"FAIL CONTRACT={CONTRACT}: use core or extended", file=sys.stderr)
    sys.exit(1)
SCHEMA_FILE = f"exponential-{CONTRACT}.openapi.json"
SCHEMA = ROOT / "schema" / SCHEMA_FILE
SOURCE = ROOT / "schema" / "SOURCE.json"
TARGET = ROOT / "src" / "generated.jl"
# Prose and validation keywords: the types do not check them (minimum and maximum of a parameter excepted), the API does
DOC_KEYS = {"description", "format", "minimum", "maximum", "deprecated", "example", "examples", "title", "default",
            "pattern", "minLength", "maxLength", "minItems", "maxItems", "uniqueItems", "exclusiveMinimum",
            "exclusiveMaximum", "multipleOf"}
METHODS = ("get", "post", "put", "patch", "delete")
# Functions of src/ExponentialCMS.jl written by hand: an operation must not be named like one of them
RESERVED = {"resolve", "request", "operation", "value", "each_child", "children_table", "datetime", "field",
            "build_request", "param_text", "api_error", "header", "etag", "schema_hash", "request_id", "cache_tags",
            "retry_after", "rate_limit_remaining", "schema_matches", "http_transport"}
JULIA_KEYWORDS = {"baremodule", "begin", "break", "catch", "const", "continue", "do", "else", "elseif", "end",
                  "export", "false", "finally", "for", "function", "global", "if", "import", "let", "local", "macro",
                  "module", "public", "quote", "return", "struct", "true", "try", "using", "while"}
# Names Julia's Base exports: a schema with one of them is renamed <Name>Value, so the module never shadows Base.
BASE_NAMES = {"Matrix", "Vector", "Array", "Dict", "Set", "Pair", "Type", "Function", "Module", "String", "Symbol",
              "Number", "Char", "Text", "Tuple", "Union", "Nothing", "Missing", "Some", "Val", "Ref", "Expr", "Task",
              "Channel", "Timer", "Condition", "Event", "Real", "Integer", "Signed", "Unsigned", "Rational",
              "Complex", "Irrational", "Base", "Core", "Main", "Enum", "Cmd", "IO", "Iterators", "Filesystem"}


def fail(message):
    print(f"FAIL {message}", file=sys.stderr)
    sys.exit(1)


def words(name):
    text = re.sub(r"[^A-Za-z0-9]+", " ", name)
    text = re.sub(r"([a-z0-9])([A-Z])", r"\1 \2", text)
    text = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1 \2", text)
    return [w.lower() for w in text.split()]


def pascal(name):
    return "".join(w[:1].upper() + w[1:] for w in words(name))


def snake(name):
    ident = "_".join(words(name))
    return ident + "_" if ident in JULIA_KEYWORDS else ident


def check_keys(schema, allowed, where):
    unknown = set(schema) - allowed - DOC_KEYS
    unknown = {k for k in unknown if not k.startswith("x-")}
    if unknown:
        fail(f"{where}: the generator does not know {sorted(unknown)}")


class Contract:
    def __init__(self, document):
        self.document = document
        self.types = {}  # name -> ("object", fields, description) | ("enum", values, description) | ("alias", ir, description)
        components = document.get("components", {})
        self.schemas = components.get("schemas", {})
        self.parameters = components.get("parameters", {})
        self.request_types = set()  # the inline schemas of request bodies: their structs leave out nothing fields
        for name, schema in self.schemas.items():
            self.component(name, schema)
        self.operations = [self.operation(path, method, op)
                           for path, item in document["paths"].items()
                           for method, op in item.items()]

    def register(self, name, entry):
        if name in self.types:
            if self.types[name] == entry:
                return
            fail(f"two types are named {name}")
        self.types[name] = entry

    def component(self, name, schema):
        if "allOf" in schema:
            check_keys(schema, {"allOf"}, name)
            parts = schema["allOf"]
            if len(parts) != 1 or set(parts[0]) != {"$ref"}:
                fail(f"{name}: allOf is supported with one $ref only")
            self.register(name, ("alias", ("ref", self.ref_name(parts[0]["$ref"])), schema.get("description")))
            return
        ir = self.parse(schema, name)
        if ir != ("ref", name) and ir != ("enum", name):
            self.register(name, ("alias", ir, schema.get("description")))

    def ref_name(self, ref):
        prefix = "#/components/schemas/"
        if not ref.startswith(prefix) or ref[len(prefix):] not in self.schemas:
            fail(f"unknown $ref {ref}")
        return ref[len(prefix):]

    def parse(self, schema, hint):
        """The type of a schema: ("integer"), ("number"), ("boolean"), ("string"), ("datetime"), ("ref", name),
        ("enum", name), ("list", ir), ("map"), ("any") (a JSON value as it is: a oneOf of several shapes, a list of
        several types), ("null", ir)."""
        if "$ref" in schema:
            check_keys(schema, {"$ref"}, hint)
            return ("ref", self.ref_name(schema["$ref"]))
        if "oneOf" in schema:
            check_keys(schema, {"oneOf"}, hint)
            options = schema["oneOf"]
            rest = [o for o in options if o != {"type": "null"}]
            if len(rest) == 1:
                return ("null", self.parse(rest[0], hint))
            # several shapes: the JSON value as it is
            return ("null", ("any",)) if len(rest) < len(options) else ("any",)
        kind = schema.get("type")
        nullable = False
        if isinstance(kind, list):
            nullable = "null" in kind
            kinds = [k for k in kind if k != "null"]
            if len(kinds) != 1:
                # several types: the JSON value as it is
                return ("null", ("any",)) if nullable else ("any",)
            kind = kinds[0]
        if "enum" in schema:
            check_keys(schema, {"type", "enum"}, hint)
            if kind != "string":
                fail(f"{hint}: only string enums are supported")
            values = [v for v in schema["enum"] if v is not None]
            self.register(hint, ("enum", values, schema.get("description")))
            ir = ("enum", hint)
        elif kind in ("integer", "number", "boolean"):
            check_keys(schema, {"type"}, hint)
            ir = (kind,)
        elif kind == "string":
            check_keys(schema, {"type"}, hint)
            ir = ("datetime",) if schema.get("format") == "date-time" else ("string",)
        elif kind == "array":
            check_keys(schema, {"type", "items"}, hint)
            ir = ("list", self.parse(schema["items"], hint + "Item"))
        elif kind == "object":
            check_keys(schema, {"type", "properties", "required", "additionalProperties"}, hint)
            if schema.get("properties"):
                # additionalProperties false, true or a schema: the struct has the named properties; more keys (a
                # map of typed values next to them) are not kept
                self.struct(hint, schema)
                ir = ("ref", hint)
            else:
                # no properties: a map, of any values (true, absent, false) or of typed values (a schema)
                if not isinstance(schema.get("additionalProperties", True), (bool, dict)):
                    fail(f"{hint}: additionalProperties is not supported as {schema['additionalProperties']!r}")
                ir = ("map",)
        else:
            fail(f"{hint}: the type {kind!r} is not supported")
        return ("null", ir) if nullable else ir

    def struct(self, name, schema):
        required = set(schema.get("required", []))
        fields = []
        self.register(name, ("object", fields, schema.get("description")))
        for prop, sub in schema["properties"].items():
            ir = self.parse(sub, name + pascal(prop))
            fields.append({"wire": prop, "ir": ir, "required": prop in required,
                           "description": sub.get("description"), "deprecated": sub.get("deprecated", False)})
        unknown = required - set(schema["properties"])
        if unknown:
            fail(f"{name}: required names unknown properties {sorted(unknown)}")

    def parameter(self, param, op_name):
        component = None
        if "$ref" in param:
            prefix = "#/components/parameters/"
            ref = param["$ref"]
            if not ref.startswith(prefix) or ref[len(prefix):] not in self.parameters:
                fail(f"unknown parameter {ref}")
            component = ref[len(prefix):]
            param = self.parameters[component]
        check_keys(param, {"name", "in", "required", "schema", "style", "explode"}, f"{op_name} parameter")
        where = param["in"]
        if where not in ("path", "query", "header"):
            fail(f"{op_name}: parameters in {where} are not supported")
        hint = component if component else op_name + pascal(param["name"])
        schema = param["schema"]
        ir = self.parse(schema, hint)
        if ir[0] == "list":
            # style form, explode false: the values comma separated
            if where != "query" or param.get("style", "form") != "form" or param.get("explode", True) is not False:
                fail(f"{op_name}: the list parameter {param['name']} is supported as style form, explode false only")
            if ir[1][0] not in ("integer", "number", "boolean", "string", "enum"):
                fail(f"{op_name}: the list parameter {param['name']} has items that are not supported")
            schema = schema["items"]
        elif ir[0] in ("map", "null", "ref", "any"):
            fail(f"{op_name}: the parameter {param['name']} has a type that is not supported")
        return {"wire": param["name"], "name": snake(param["name"]), "in": where,
                "required": where == "path" or param.get("required", False), "ir": ir,
                "minimum": schema.get("minimum"), "maximum": schema.get("maximum"),
                "description": param.get("description")}

    def operation(self, path, method, op):
        if method not in METHODS:
            fail(f"{method.upper()} {path}: the method is not supported")
        check_keys(op, {"operationId", "tags", "summary", "parameters", "requestBody", "responses", "security"}, path)
        op_id = op.get("operationId") or fail(f"{path}: no operationId")
        params = [self.parameter(p, pascal(op_id)) for p in op.get("parameters", [])]
        names = [p["name"] for p in params]
        if len(set(names)) != len(names) or "body" in names or "client" in names:
            fail(f"{op_id}: two parameters have the same Julia name, or one is named body or client")
        if snake(op_id) in RESERVED:
            fail(f"{op_id}: the function {snake(op_id)} is written by hand in src/ExponentialCMS.jl")
        body = None
        if "requestBody" in op:
            request = op["requestBody"]
            check_keys(request, {"required", "content"}, f"{op_id} request body")
            if set(request.get("content", {})) != {"application/json"}:
                fail(f"{op_id}: the request body is supported as application/json only")
            before = set(self.types)
            body_ir = self.parse(request["content"]["application/json"]["schema"], pascal(op_id) + "Request")
            self.request_types |= set(self.types) - before
            if body_ir[0] not in ("ref", "map", "any"):
                fail(f"{op_id}: the request body is supported as an object only")
            body = {"ir": body_ir, "required": request.get("required", False)}
        ok = op["responses"].get("200") or fail(f"{op_id}: no 200 answer")
        content = ok.get("content", {}).get("application/json") or fail(f"{op_id}: the 200 answer is not JSON")
        result = self.parse(content["schema"], pascal(op_id) + "Result")
        segments = []
        for segment in path.strip("/").split("/"):
            match = re.fullmatch(r"\{(.+)\}", segment)
            if match:
                found = [p for p in params if p["in"] == "path" and p["wire"] == match.group(1)]
                if len(found) != 1:
                    fail(f"{op_id}: the path parameter {segment} is not described")
                segments.append(("param", found[0]["name"]))
            elif "{" in segment or "}" in segment:
                fail(f"{op_id}: the path segment {segment} is not supported")
            else:
                segments.append(("literal", segment))
        return {"id": op_id, "method": snake(op_id), "http_method": method.upper(), "path": path,
                "summary": op.get("summary"), "params": params, "body": body, "result": result, "segments": segments}


def jl_string(text):
    """A Julia string literal: backslash, quote and $ escaped, control characters as \\x escapes."""
    out = []
    for ch in text:
        code = ord(ch)
        if ch in ("\\", '"', "$"):
            out.append("\\" + ch)
        elif ch == "\n":
            out.append("\\n")
        elif code < 32 or code == 127:
            out.append(f"\\x{code:02x}")
        else:
            out.append(ch)
    return '"' + "".join(out) + '"'


def doc_text(text):
    """Text for the inside of a triple-quoted docstring."""
    return jl_string(text or "")[1:-1].replace("\\n", "\n")


class Julia:
    def __init__(self, contract):
        self.contract = contract
        self.names = {name: (name + "Value" if name in BASE_NAMES else name) for name in contract.types}

    def type_name(self, name):
        return self.names[name]

    def jl_type(self, ir):
        kind = ir[0]
        if kind == "integer":
            return "Int64"
        if kind == "number":
            return "Float64"
        if kind == "boolean":
            return "Bool"
        if kind in ("string", "datetime", "enum"):
            # an enum of an answer is open: a newer installation may send a value this client does not know
            return "String"
        if kind == "map":
            return "Dict{String,Any}"
        if kind == "any":
            return "Any"
        if kind == "ref":
            entry = self.contract.types[ir[1]]
            if entry[0] == "enum":
                return "String"
            if entry[0] == "alias":
                # the type itself: an alias (Content) is defined after the structs that name it
                return self.jl_type(entry[1])
            return self.type_name(ir[1])
        if kind == "list":
            return f"Vector{{{self.jl_type(ir[1])}}}"
        if kind == "null":
            return f"Union{{Nothing,{self.jl_type(ir[1])}}}"
        fail(f"no Julia type for {ir}")

    def default(self, ir):
        """The default of a required field that is not nullable (a missing one reads as this)."""
        kind = ir[0]
        if kind == "integer":
            return "0"
        if kind == "number":
            return "0.0"
        if kind == "boolean":
            return "false"
        if kind in ("string", "datetime", "enum"):
            return '""'
        if kind == "map":
            return "Dict{String,Any}()"
        if kind == "any":
            return "nothing"
        if kind == "list":
            return f"{self.jl_type(ir[1])}[]"
        if kind == "ref":
            entry = self.contract.types[ir[1]]
            if entry[0] == "enum":
                return '""'
            if entry[0] == "alias":
                return self.default(entry[1])
            return f"{self.type_name(ir[1])}()"
        fail(f"no default for {ir}")

    def describe(self, ir):
        kind = ir[0]
        if kind in ("ref",):
            return self.jl_type(ir)
        if kind == "enum":
            return "one of " + ", ".join(self.contract.types[ir[1]][1])
        if kind == "null":
            return self.describe(ir[1]) + " or nothing"
        if kind == "list":
            return "list of " + self.describe(ir[1])
        if kind == "datetime":
            return "date and time (ISO 8601 text; see `ExponentialCMS.datetime`)"
        return {"integer": "integer", "number": "number", "boolean": "boolean", "string": "text",
                "map": "JSON object", "any": "JSON value"}[kind]

    def deps(self, ir, out):
        kind = ir[0]
        if kind == "ref":
            entry = self.contract.types[ir[1]]
            if entry[0] == "object":
                out.add(ir[1])
            elif entry[0] == "alias":
                self.deps(entry[1], out)
        elif kind in ("list", "null"):
            self.deps(ir[1], out)

    def ordered(self):
        """The object schemas, each after the ones its fields name. A schema may hold a list of itself or itself or null
        (a mutable struct may name itself); any other cycle is an error."""
        objects = sorted(n for n, e in self.contract.types.items() if e[0] == "object")
        done, order, visiting = set(), [], set()

        def visit(name):
            if name in done:
                return
            if name in visiting:
                fail(f"{name}: the schemas name each other in a cycle")
            visiting.add(name)
            needs = set()
            for field in self.contract.types[name][1]:
                own = set()
                self.deps(field["ir"], own)
                if name in own and field["ir"][0] not in ("list", "null"):
                    fail(f"{name}: the schema always contains itself")
                needs |= own - {name}
            for need in sorted(needs):
                visit(need)
            visiting.discard(name)
            done.add(name)
            order.append(name)

        for name in objects:
            visit(name)
        return order

    def struct(self, name):
        _, fields, description = self.contract.types[name]
        jname = self.type_name(name)
        out = ['"""', f"    {jname}", ""]
        if description:
            out += [doc_text(description), ""]
        out.append(f"The schema `{name}` of the contract." if jname == name else
                   f"The schema `{name}` of the contract (named `{jname}` here: `{name}` is a name of Julia's Base).")
        out.append("")
        out.append("# Fields")
        out.append("")
        names = []
        for field in fields:
            fname = snake(field["wire"])
            names.append((fname, field["wire"]))
            line = f"- `{fname}` (`{field['wire']}`): {self.describe(field['ir'])}"
            if field["required"]:
                line += ", always sent"
            if field["deprecated"]:
                line += ", deprecated"
            if field["description"]:
                line += ". " + doc_text(field["description"])
            out.append(line)
        if len(set(n for n, _ in names)) != len(names):
            fail(f"{name}: two fields have the same Julia name")
        request = name in self.contract.request_types
        if request:
            out.append("")
            out.append("A request body: every field is `nothing` until it is set, and a field that is `nothing` is not "
                       "sent (a `Dict` with the names of the API sends `nothing` as null).")
        out.append('"""')
        out.append(f"Base.@kwdef mutable struct {jname}")
        for field in fields:
            ir = field["ir"]
            if field["required"] and ir[0] != "null" and not request:
                out.append(f"    {snake(field['wire'])}::{self.jl_type(ir)} = {self.default(ir)}")
            else:
                inner = ir[1] if ir[0] == "null" else ir
                out.append(f"    {snake(field['wire'])}::Union{{Nothing,{self.jl_type(inner)}}} = nothing")
        out.append("end")
        out.append(f"StructTypes.StructType(::Type{{{jname}}}) = StructTypes.Mutable()")
        if request:
            out.append(f"StructTypes.omitempties(::Type{{{jname}}}) = true")
        renamed = [(n, w) for n, w in names if n != w]
        if renamed:
            pairs = ", ".join(f"(:{n}, :{w})" for n, w in renamed)
            out.append(f"StructTypes.names(::Type{{{jname}}}) = ({pairs},)")
        out.append("")
        return out

    def param(self, p):
        ir = p["ir"]
        is_list = ir[0] == "list"
        if is_list:
            ir = ir[1]
        kind = ir[0]
        values = "String[]"
        if kind == "enum":
            values = "String[" + ", ".join(jl_string(v) for v in self.contract.types[ir[1]][1]) + "]"
        elif kind == "datetime":
            kind = "string"
        minimum = "nothing" if p["minimum"] is None else str(p["minimum"])
        maximum = "nothing" if p["maximum"] is None else str(p["maximum"])
        return (f"Param(:{p['name']}, {jl_string(p['wire'])}, :{p['in']}, {'true' if p['required'] else 'false'}, "
                f":{kind}, {values}, {minimum}, {maximum}, {jl_string(p['description'] or '')}, "
                f"{'true' if is_list else 'false'})")

    def body_type(self, op):
        """The type of a request body argument: its struct (or the type of its schema), or a Dict."""
        ir = op["body"]["ir"]
        if ir[0] == "ref" and self.contract.types[ir[1]][0] == "object":
            return f"Union{{{self.type_name(ir[1])},AbstractDict}}"
        return "Any"

    def function(self, index, op):
        required = [p for p in op["params"] if p["required"]]
        optional = [p for p in op["params"] if not p["required"]]
        body = op["body"]
        result = self.jl_type(op["result"])
        positional = "".join(f", {p['name']}" for p in required)
        call_positional = positional
        sig_positional = positional
        kw_names = [p["name"] for p in optional]
        if body and body["required"]:
            positional += f", body::{self.body_type(op)}"
            call_positional += ", body"
            sig_positional += ", body"
        elif body:
            kw_names.append("body")
        kwargs = ", ".join(f"{name}=nothing" for name in kw_names)
        sig_kw = ("; " + ", ".join(kw_names)) if kw_names else ""
        arg_names = [p["name"] for p in op["params"]] + (["body"] if body else [])
        args = ", ".join(f":{name} => {name}" for name in arg_names)
        pass_kw = ("; " + ", ".join(f"{name}={name}" for name in kw_names)) if kw_names else ""
        lines = []
        arg_doc = []
        for p in op["params"]:
            text = f"- `{p['name']}`"
            text += " (required)" if p["required"] else ""
            text += f": {self.describe(p['ir'])}"
            if p["minimum"] is not None:
                text += f", at least {p['minimum']}"
            if p["maximum"] is not None:
                text += f", at most {p['maximum']}"
            if p["description"]:
                text += ". " + doc_text(p["description"])
            text += f" (`{p['wire']}` in the {p['in']})"
            arg_doc.append(text)
        if body:
            kind = (f"a [`{self.type_name(body['ir'][1])}`](@ref) or a `Dict` with the names of the API"
                    if body["ir"][0] == "ref" and self.contract.types[body["ir"][1]][0] == "object" else
                    "a `Dict` with the names of the API")
            arg_doc.append(f"- `body`{' (required)' if body['required'] else ''}: the request body, {kind}, sent as "
                           "JSON")
        summary = doc_text(op["summary"] or op["id"])
        method = op["method"]
        lines += ['"""', f"    {method}(client::Client{sig_positional}{sig_kw}) -> {result}", "",
                  summary, "",
                  f"`{op['http_method']} {op['path']}` (operation `{op['id']}`). Throws [`ApiError`](@ref) for an error answer,",
                  "[`NotModified`](@ref) for 304 (with `if_none_match`), [`TransportError`](@ref) when there is no",
                  f"answer and `ArgumentError` for an argument the contract does not allow. [`{method}_response`](@ref)",
                  "answers the same with its status and headers."]
        if arg_doc:
            lines += ["", "# Arguments", ""] + arg_doc
        lines += ['"""',
                  f"function {method}(client::Client{positional}{('; ' + kwargs) if kwargs else ''})",
                  f"    return value({method}_response(client{call_positional}{pass_kw}))",
                  "end", "",
                  '"""',
                  f"    {method}_response(client::Client{sig_positional}{sig_kw}) -> Response{{{result}}}", "",
                  f"[`{method}`](@ref) with the answer's status and headers ([`Response`](@ref)): on 304 (with",
                  "`if_none_match`) its value is `nothing` and [`isnotmodified`](@ref) is true.",
                  '"""',
                  f"function {method}_response(client::Client{positional}{('; ' + kwargs) if kwargs else ''})",
                  f"    return request(client, OPERATIONS[{index}], Dict{{Symbol,Any}}({args}))",
                  "end", ""]
        return lines


def generate(contract, source):
    jl = Julia(contract)
    out = [f"# Generated by scripts/generate.py from schema/{SCHEMA_FILE} (schema {source['schemaHash']}).",
           "# Do not edit: change the generator and run scripts/generate.sh.",
           "",
           '"""',
           "The schema hash of the contract this client was generated from (`X-Exponential-Schema` of a server that",
           "serves the same contract).",
           '"""',
           f"const SCHEMA_HASH = {jl_string(source['schemaHash'])}",
           ""]
    for name in jl.ordered():
        out += jl.struct(name)
    aliases = sorted(n for n, e in contract.types.items() if e[0] == "alias")
    for name in aliases:
        _, ir, description = contract.types[name]
        out += ['"""', f"    {jl.type_name(name)}", ""]
        if description:
            out += [doc_text(description), ""]
        out += [f"The schema `{name}` of the contract: the same as `{jl.jl_type(ir)}`.", '"""',
                f"const {jl.type_name(name)} = {jl.jl_type(ir)}", ""]
    enums = sorted(n for n, e in contract.types.items() if e[0] == "enum")
    out += ['"""',
            "The values of every enumeration of the contract, by schema name. Answers keep an enumeration as text: a",
            "newer installation may send a value this client does not know.",
            '"""',
            "const ENUMS = Dict{String,Vector{String}}("]
    for name in enums:
        out.append(f"    {jl_string(name)} => String[{', '.join(jl_string(v) for v in contract.types[name][1])}],")
    out += [")", ""]
    exported = [jl.type_name(n) for n in jl.ordered()] + [jl.type_name(n) for n in aliases]
    out += ['"""',
            "Every type of the contract, by its schema name.",
            '"""',
            "const SCHEMAS = Dict{String,Type}("]
    for name in sorted(n for n, e in contract.types.items() if e[0] in ("object", "alias")):
        out.append(f"    {jl_string(name)} => {jl.type_name(name)},")
    out += [")", ""]
    out += ['"""',
            "Every operation of the contract, in contract order ([`Operation`](@ref)).",
            '"""',
            "const OPERATIONS = Operation["]
    for op in contract.operations:
        segs = ", ".join(jl_string(v) if k == "literal" else f":{v}" for k, v in op["segments"])
        params = ",\n            ".join(jl.param(p) for p in op["params"])
        out.append(f"    Operation({jl_string(op['id'])}, :{op['method']}, {jl_string(op['http_method'])}, "
                   f"{jl_string(op['path'])},")
        out.append(f"        {jl_string(op['summary'] or op['id'])},")
        out.append(f"        Union{{String,Symbol}}[{segs}],")
        out.append(f"        Param[{params}],")
        body = op["body"]
        body_type = "nothing"
        if body:
            body_type = (jl.type_name(body["ir"][1]) if body["ir"][0] == "ref"
                         and contract.types[body["ir"][1]][0] == "object" else "Dict{String,Any}")
        out.append(f"        {jl.jl_type(op['result'])}, {body_type}, {'true' if body and body['required'] else 'false'}),")
    out += ["]", ""]
    for index, op in enumerate(contract.operations, start=1):
        out += jl.function(index, op)
    methods = [op["method"] for op in contract.operations]
    out.append("export " + ", ".join(exported))
    out.append("export " + ", ".join(m for name in methods for m in (name, name + "_response")))
    return "\n".join(out) + "\n"


def main():
    document = json.loads(SCHEMA.read_text())
    if not str(document.get("openapi", "")).startswith("3.1"):
        fail("the contract is not OpenAPI 3.1")
    source = json.loads(SOURCE.read_text())
    contract = Contract(document)
    TARGET.write_text(generate(contract, source))
    print(f"PASS {len(contract.types)} types, {len(contract.operations)} operations, schema {source['schemaHash']}")


if __name__ == "__main__":
    main()
