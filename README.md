# ExponentialCMS.jl (exponentialcms-client-julia)

The Julia client of the [Exponential](https://github.com/se7enxweb/exponential) content REST API
(`/api/content/v1`), generated from the kernel's headless contract: the OpenAPI 3.1 document every installation serves
at `/api/openapi.json` and the kernel keeps as `share/api/exponential-core.openapi.json` (copied to `schema/`, with
its source commit and schema hash in `schema/SOURCE.json`).

Julia 1.10 (the long-term support release) and later, on [HTTP.jl](https://github.com/JuliaWeb/HTTP.jl), with
[JSON3](https://github.com/quinnj/JSON3.jl) and [StructTypes](https://github.com/JuliaData/StructTypes.jl): every
answer is read into a typed struct of the contract.

Nothing in `src/generated.jl` is written by hand: `scripts/generate.sh` generates it from the contract (a struct for
every schema, every operation with its parameters and two functions for it, the schema hash), and CI fails when the
committed file differs from what the contract generates. The Contract workflow takes the kernel's current contract
every day, validates it as OpenAPI 3.1, regenerates the client and opens a pull request.

## Install

```julia
pkg> add https://github.com/se7enxweb/exponentialcms-client-julia
```

Once the package is in Julia's General registry: `pkg> add ExponentialCMS`.

## Use

```julia
using ExponentialCMS

client = Client("https://www.example.com/api/content/v1";
                language="eng-GB", token=get(ENV, "EXPONENTIAL_API_KEY", nothing))

page = list_children(client, 2; limit=10, sort="PUBLISHED", order="DESC")
for item in page.items
    println(item.id, " ", item.name, " ", item.class_identifier)
    image = ExponentialCMS.field(item, "image")
    image === nothing || println("  image ", image["url"])
end

try
    get_content(client, 999)
catch e
    e isa ApiError && isnotfound(e) && println("not there, or not readable")
end
```

- Every operation of the contract is a function: `list_classes`, `get_class`, `get_content`,
  `get_content_by_remote_id`, `get_location`, `list_children`, `resolve_path`, `search`, `get_version`,
  `get_open_api_document`. The required parameters are positional, in contract order; the optional ones are keyword
  arguments by their snake_case name (`limit`, `offset`, `cursor`, `sort`, `order`, `class`, `depth`, `lang`,
  `image_aliases`, `if_none_match` ...). Arguments are checked against the contract (types, enumerations, ranges)
  before anything is sent; a wrong one is an `ArgumentError`.
- Answers are typed structs with snake_case fields: `Content`, `ContentPage`, `Location`, `ContentClass`,
  `Version`, `Problem` ... The fields of a content are keyed by the attribute identifier, as a `Dict{String,Any}`;
  `ExponentialCMS.field(content, name)` reads one. Dates stay ISO 8601 text; `ExponentialCMS.datetime(text)` makes
  a `DateTime` in UTC.
- Each function has a `_response` variant (`get_content_response` ...) that answers an `ExponentialCMS.Response`:
  `value`, `status` and `meta`, the headers: `ExponentialCMS.etag(meta)`, `schema_hash(meta)`
  (`X-Exponential-Schema`), `cache_tags(meta)`, `request_id(meta)`, `retry_after(meta)`. `schema_matches(meta)`
  compares the server's schema hash with `ExponentialCMS.SCHEMA_HASH`, the hash this client was generated from.
- Errors: `ApiError` (an error answer: `status`, the RFC 9457 problem details `code`, `title`, `detail`,
  `request_id`, and `retry_after`; `isnotfound`, `israte_limited`, `isunauthorized`), `TransportError` (no answer).
- ETag: pass `if_none_match = ExponentialCMS.etag(meta)` of an earlier answer. When the content is unchanged the
  plain function throws `NotModified`, and the `_response` variant answers `isnotmodified(response) == true` with
  `value === nothing`: the copy you have is current.
- `each_child(client, location_id; options...)` iterates every child, page by page through the cursors.
- `children_table(page)` answers the items of a page as rows (named tuples), the table any Tables.jl sink reads:
  `DataFrame(children_table(page))`.
- The options of `Client`: `language`, `image_aliases` (a string or a vector), `token` (a personal API key
  `expk_...` or an OAuth2 access token; without one the requests run as the anonymous user), `user_agent`,
  `timeout` (seconds, 30) and `transport`, a function `(method, url, headers, timeout) -> (status, headers, body)`
  in place of HTTP.jl (for tests, proxies, logging).
- `ExponentialCMS.OPERATIONS`, `ExponentialCMS.SCHEMAS` and `ExponentialCMS.ENUMS` are the contract as data.

The manual (Documenter) is built by CI from `docs/`; build it yourself with
`julia --project=docs -e 'using Pkg; Pkg.develop(PackageSpec(path=pwd())); Pkg.instantiate()'` and
`julia --project=docs docs/make.jl`.

## Your own classes

This client covers the kernel's core contract: the operations and value types every installation has. A class's
content comes as `Content` with its fields as JSON values. For the schemas of your site's own classes, point the
generator at its document: `scripts/generate.sh` with `schema/exponential-core.openapi.json` replaced by
`https://www.example.com/api/openapi.json`.

## Other clients

The same contract, generated for other platforms. The contract itself is described in the
[headless guides](https://github.com/se7enxweb/exponential/tree/main/doc/eng-us/headless) and on
[eZpedia](https://ezpedia.exponential.earth/en/exp/headless).

- Go: [github.com/se7enxweb/exponentialcms-client-go](https://pkg.go.dev/github.com/se7enxweb/exponentialcms-client-go)
- TypeScript: [@exponentialcms/client-typescript](https://www.npmjs.com/package/@exponentialcms/client-typescript) on npm
- Python: [exponentialcms-client](https://pypi.org/project/exponentialcms-client/) on PyPI
- Rust: [exponentialcms-client](https://crates.io/crates/exponentialcms-client) on crates.io
- Ruby: [exponentialcms-client](https://rubygems.org/gems/exponentialcms-client) on RubyGems
- Elixir and Erlang: [exponentialcms-client-elixir](https://github.com/se7enxweb/exponentialcms-client-elixir)
- Dart and Flutter: [exponentialcms_client](https://pub.dev/packages/exponentialcms_client) on pub.dev
- PHP: [se7enxweb/exponentialcms-client-php](https://packagist.org/packages/se7enxweb/exponentialcms-client-php) on Packagist
- Swift and Objective-C: [exponentialcms-client-swift](https://swiftpackageindex.com/se7enxweb/exponentialcms-client-swift) for Swift Package Manager
- C++/Qt (KDE): [exponentialcms-client-qt](https://github.com/se7enxweb/exponentialcms-client-qt)
- Vala/GObject (GNOME): [exponentialcms-client-vala](https://github.com/se7enxweb/exponentialcms-client-vala)
- Haiku: [exponentialcms-client-haiku](https://github.com/se7enxweb/exponentialcms-client-haiku), native C++ on the Network Kit
- Amiga: [exponentialcms-client-amiga](https://github.com/se7enxweb/exponentialcms-client-amiga), AmigaOS 3.x, 4.x and MorphOS
- Lua: [exponentialcms-client-lua](https://github.com/se7enxweb/exponentialcms-client-lua/releases), Lua 5.1 to 5.4 and LuaJIT, OpenResty and Neovim
- A Flutter reader app built on the Dart client: [exponentialcms-example-flutter](https://github.com/se7enxweb/exponentialcms-example-flutter)

## Versions

The first version is 0.0.1 (`version` in Project.toml and `ExponentialCMS.CLIENT_VERSION`). A version is a tag
`v<version>` on `main`; a published version is never changed or replaced. The supported Julia versions only grow in
a new version.

## Licensing

MIT OR LGPL-2.1-or-later OR GPL-2.0-or-later, at your choice. See [LICENSING.md](LICENSING.md).
