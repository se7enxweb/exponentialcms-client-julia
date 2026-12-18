# ExponentialCMS.jl

```@meta
CurrentModule = ExponentialCMS
```

The Julia client of the [Exponential](https://github.com/se7enxweb/exponential) content REST API
(`/api/content/v1`), generated from the kernel's headless contract (OpenAPI 3.1).

```julia
using ExponentialCMS

client = Client("https://www.example.com/api/content/v1"; language="eng-GB", token=get(ENV, "EXPONENTIAL_API_KEY", nothing))

page = list_children(client, 2; limit=10, sort="PUBLISHED", order="DESC")
for item in page.items
    println(item.id, " ", item.name, " ", item.class_identifier)
end

content = get_content(client, 57)
ExponentialCMS.field(content, "title")
```

- Every operation of the contract is a function, GET, POST, PUT, PATCH and DELETE alike: [`list_classes`](@ref),
  [`get_class`](@ref), [`get_content`](@ref), [`get_content_by_remote_id`](@ref), [`get_location`](@ref),
  [`list_children`](@ref), [`resolve_path`](@ref), [`search`](@ref), [`get_version`](@ref),
  [`get_open_api_document`](@ref), [`editorial_location_move`](@ref) and the other editorial, media and access
  operations. Required parameters are positional, then the request body when the operation requires one; the
  optional ones are keyword arguments by their snake_case name (`body` for an optional request body). A body is
  the struct of its schema or a `Dict`, sent as JSON. [`resolve`](@ref) sends a URL alias as `urlAlias` and as
  `path`, so that kernels from before `urlAlias` answer too. Each has a
  `_response` variant that answers a [`Response`](@ref) with the status and the headers ([`ResponseMeta`](@ref)).
- Answers are typed: [`Content`](@ref), [`ContentPage`](@ref), [`ContentClass`](@ref), [`Version`](@ref) ...;
  the fields of a content (their shape depends on its class) are a `Dict{String,Any}`.
- Errors: [`ApiError`](@ref) with the RFC 9457 problem details, [`NotModified`](@ref) for 304 with
  `if_none_match`, [`TransportError`](@ref) when there is no answer, `ArgumentError` for an argument the contract
  does not allow (nothing is sent).
- [`each_child`](@ref) iterates every child through the cursors; [`children_table`](@ref) turns a page into rows
  for DataFrames.jl or any Tables.jl sink.
- [`SCHEMA_HASH`](@ref) is the hash of the contract this client was generated from; [`schema_matches`](@ref) tells
  whether a server serves the same one.
