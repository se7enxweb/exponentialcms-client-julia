"""
    ExponentialCMS

The Julia client of the Exponential content REST API (`/api/content/v1`), generated from the kernel's core contract.

```julia
using ExponentialCMS
client = Client("https://www.example.com/api/content/v1"; language="eng-GB")
page = list_children(client, 2; limit=10, sort="PUBLISHED", order="DESC")
for item in page.items
    println(item.id, " ", item.name)
end
```

Every operation of the contract is a function (and a `_response` variant with the status and headers), GET, POST,
PUT, PATCH and DELETE alike; every object schema is a struct ([`Content`](@ref), [`ContentPage`](@ref),
[`Version`](@ref) ...). A request body is the struct of its schema or a `Dict` with the names of the API, sent as
JSON; a list parameter is a vector, sent comma separated. The generated part is
`src/generated.jl`; never edit it.
"""
module ExponentialCMS

using Dates
using HTTP
using JSON3
using StructTypes

export Client, ApiError, NotModified, TransportError
export isnotfound, israte_limited, isunauthorized, isnotmodified
export each_child, children_table, schema_matches, resolve

"""The version of this client."""
const CLIENT_VERSION = v"0.0.2"

"""The User-Agent the client sends unless it is given another."""
const USER_AGENT = "exponentialcms-client-julia/$(CLIENT_VERSION)"

"""Seconds a request may take unless the client is given another timeout."""
const DEFAULT_TIMEOUT = 30

"""
    Param

A parameter of an operation: its Julia `name`, its `wire` name, where it goes (`location`: `:path`, `:query` or
`:header`), whether it is `required`, its `kind` (`:integer`, `:number`, `:boolean`, `:string` or `:enum`), the
allowed `values` of an enumeration, the `minimum` and `maximum` of an integer, its `description` and whether it is a
`list` of such values (sent comma separated).
"""
struct Param
    name::Symbol
    wire::String
    location::Symbol
    required::Bool
    kind::Symbol
    values::Vector{String}
    minimum::Union{Nothing,Int}
    maximum::Union{Nothing,Int}
    description::String
    list::Bool
end

"""
    Operation

An operation of the contract: its `id` (operationId), the Julia function `name`, its HTTP `method`, its `path`,
`summary`, the path `segments` (a `String` is literal, a `Symbol` names a parameter), its `params`
([`Param`](@ref)), the type of its answer (`result`), the type of its request body (`body`, `nothing` without one)
and whether the body is required.
"""
struct Operation
    id::String
    name::Symbol
    method::String
    path::String
    summary::String
    segments::Vector{Union{String,Symbol}}
    params::Vector{Param}
    result::Type
    body::Union{Nothing,Type}
    body_required::Bool
end

"""
    http_transport(method, url, headers, timeout[, body]) -> (status, headers, body)

The default transport: HTTP.jl, without retries and without turning an error status into an exception. A transport
of your own (`Client(...; transport=f)`) takes the same arguments and answers the status (`Int`), the headers
(`Vector{Pair{String,String}}`) and the body (`Vector{UInt8}`); it throws when there is no answer. A request with a
body (JSON text, with a `Content-Type` header) passes it as a fifth argument.
"""
function http_transport(method::String, url::String, headers::Vector{Pair{String,String}}, timeout::Real,
                        body::AbstractString="")
    response = HTTP.request(method, url, headers, body; status_exception=false, retry=false, redirect=true,
                            readtimeout=round(Int, timeout), connect_timeout=round(Int, timeout))
    return (Int(response.status), Pair{String,String}[String(k) => String(v) for (k, v) in response.headers],
            Vector{UInt8}(response.body))
end

"""
    Client(base_url; language=nothing, image_aliases=nothing, token=nothing, user_agent=USER_AGENT,
           timeout=DEFAULT_TIMEOUT, transport=http_transport)

A client of one installation's API, e.g. `https://www.example.com/api/content/v1`.

- `language`: the translation every request reads unless it passes `lang` (`eng-GB`).
- `image_aliases`: the image aliases every request lists unless it passes `image_aliases` (`"small,large"` or a
  vector of names).
- `token`: a personal API key (`expk_...`) or an OAuth2 access token, sent as `Authorization: Bearer`; without one
  the requests run as the anonymous user.
- `timeout`: seconds a request may take.
- `transport`: see [`http_transport`](@ref).
"""
struct Client
    base_url::String
    language::Union{Nothing,String}
    image_aliases::Union{Nothing,String}
    token::Union{Nothing,String}
    user_agent::String
    timeout::Float64
    transport::Any
end

function Client(base_url::AbstractString; language=nothing, image_aliases=nothing, token=nothing,
                user_agent::AbstractString=USER_AGENT, timeout::Real=DEFAULT_TIMEOUT, transport=http_transport)
    base = rstrip(strip(String(base_url)), '/')
    occursin(r"^https?://[^/]+", base) || throw(ArgumentError("not an http or https address: $base_url"))
    aliases = image_aliases isa AbstractVector ? join(image_aliases, ",") : image_aliases
    return Client(base, language === nothing ? nothing : String(language),
                  aliases === nothing ? nothing : String(aliases), token === nothing ? nothing : String(token),
                  String(user_agent), Float64(timeout), transport)
end

Base.show(io::IO, client::Client) = print(io, "ExponentialCMS.Client(", repr(client.base_url), ")")

"""
    ResponseMeta

The status and headers of an answer. [`etag`](@ref), [`schema_hash`](@ref), [`cache_tags`](@ref),
[`request_id`](@ref), [`retry_after`](@ref), [`rate_limit_remaining`](@ref) and [`header`](@ref) read them;
[`schema_matches`](@ref) compares the server's schema hash with [`SCHEMA_HASH`](@ref).
"""
struct ResponseMeta
    status::Int
    headers::Vector{Pair{String,String}}
end

"""
    header(meta::ResponseMeta, name) -> Union{Nothing,String}

The value of a header, by its name in any case.
"""
function header(meta::ResponseMeta, name::AbstractString)
    for (key, value) in meta.headers
        lowercase(key) == lowercase(name) && return value
    end
    return nothing
end

"""The ETag of the answer, to pass as `if_none_match` next time."""
etag(meta::ResponseMeta) = header(meta, "ETag")

"""The schema hash of the server's contract (`X-Exponential-Schema`)."""
schema_hash(meta::ResponseMeta) = header(meta, "X-Exponential-Schema")

"""The id of the request in the server's log (`X-Request-Id`)."""
request_id(meta::ResponseMeta) = header(meta, "X-Request-Id")

"""The cache tags of the answer (`X-Exponential-Cache-Tags`)."""
function cache_tags(meta::ResponseMeta)
    value = header(meta, "X-Exponential-Cache-Tags")
    value === nothing && return String[]
    return String[t for t in split(value, r"[,\s]+") if !isempty(t)]
end

"""Seconds to wait before the next request (`Retry-After`, with 429), or `nothing`."""
function retry_after(meta::ResponseMeta)
    value = header(meta, "Retry-After")
    value === nothing && return nothing
    return tryparse(Int, strip(value))
end

"""The requests left in the current window (`X-RateLimit-Remaining`), or `nothing`."""
function rate_limit_remaining(meta::ResponseMeta)
    value = header(meta, "X-RateLimit-Remaining")
    value === nothing && return nothing
    return tryparse(Int, strip(value))
end

"""
    schema_matches(meta::ResponseMeta) -> Bool

Whether the server serves the contract this client was generated from: false when its `X-Exponential-Schema`
differs from [`SCHEMA_HASH`](@ref) (the installation serves a newer or older contract), true when it sends none.
"""
function schema_matches(meta::ResponseMeta)
    hash = schema_hash(meta)
    return hash === nothing || hash == SCHEMA_HASH
end

"""
    Response{T}

An answer: its `value` (a `T`; `nothing` when it is not modified, 304), its `status`, its `meta` ([`ResponseMeta`](@ref))
and the `operation` id.
"""
struct Response{T}
    value::Union{Nothing,T}
    status::Int
    meta::ResponseMeta
    operation::String
end

"""Whether an answer is 304 Not Modified: the copy read before with its ETag is still current."""
isnotmodified(response::Response) = response.status == 304

"""
    ApiError <: Exception

An error answer of the server: its `status`, and the RFC 9457 problem details when it sent them: `code`
(`not_found`, `forbidden`, `rate_limited` ...), `title`, `detail`, `request_id`, the typed `problem`
([`Problem`](@ref)); `retry_after` (seconds, with 429), the raw `body` and the `meta` of the answer.
"""
struct ApiError <: Exception
    operation::String
    status::Int
    code::Union{Nothing,String}
    title::Union{Nothing,String}
    detail::Union{Nothing,String}
    request_id::Union{Nothing,String}
    retry_after::Union{Nothing,Int}
    problem::Any
    body::String
    meta::ResponseMeta
end

function Base.showerror(io::IO, e::ApiError)
    print(io, "ApiError: ", e.operation, " answered ", e.status)
    e.title === nothing || print(io, " ", e.title)
    e.code === nothing || print(io, " (", e.code, ")")
    e.detail === nothing || print(io, ": ", e.detail)
end

"""404: not there, or not readable for the caller."""
isnotfound(e::ApiError) = e.status == 404
"""429: too many requests; `e.retry_after` says how many seconds to wait, when the server said."""
israte_limited(e::ApiError) = e.status == 429
"""401 or 403."""
isunauthorized(e::ApiError) = e.status in (401, 403)

"""
    NotModified <: Exception

Thrown by an operation called with `if_none_match` when the answer is 304: the copy the caller has is current. The
`_response` functions answer a [`Response`](@ref) with [`isnotmodified`](@ref) instead.
"""
struct NotModified <: Exception
    operation::String
    meta::ResponseMeta
end

Base.showerror(io::IO, e::NotModified) = print(io, "NotModified: ", e.operation, " (304)")
isnotmodified(::NotModified) = true

"""
    TransportError <: Exception

No answer: the connection, TLS or the timeout failed. `cause` is the exception of the transport.
"""
struct TransportError <: Exception
    operation::String
    cause::Any
end

Base.showerror(io::IO, e::TransportError) = print(io, "TransportError: ", e.operation, ": ", sprint(showerror, e.cause))

include("generated.jl")

"""
    operation(name) -> Operation

An operation by its function name (`:get_content`) or its operationId (`"getContent"`).
"""
function operation(name::Union{Symbol,AbstractString})
    for op in OPERATIONS
        (op.name == Symbol(name) || op.id == String(name)) && return op
    end
    throw(ArgumentError("no operation $name"))
end

function param_text(op::Operation, param::Param, value)
    fail(message) = throw(ArgumentError("$(op.name): $(param.name) $message"))
    if param.list
        # style form, explode false: the values percent-encoded, comma separated (the answer is encoded already)
        value isa AbstractVector && !isempty(value) || fail("must be a vector of values")
        item = Param(param.name, param.wire, param.location, param.required, param.kind, param.values, param.minimum,
                     param.maximum, param.description, false)
        return join((escape(param_text(op, item, v)) for v in value), ",")
    end
    if param.kind == :integer
        value isa Integer && !(value isa Bool) || fail("must be an integer")
        param.minimum !== nothing && value < param.minimum && fail("must be at least $(param.minimum)")
        param.maximum !== nothing && value > param.maximum && fail("must be at most $(param.maximum)")
        return string(value)
    elseif param.kind == :number
        value isa Real && !(value isa Bool) || fail("must be a number")
        return string(value)
    elseif param.kind == :boolean
        value isa Bool || fail("must be true or false")
        return value ? "true" : "false"
    elseif param.kind == :enum
        text = value isa Symbol ? String(value) : value
        text isa AbstractString && text in param.values || fail("must be one of $(join(param.values, ", "))")
        return String(text)
    else
        value isa Integer && !(value isa Bool) && return string(value)
        value isa AbstractString || fail("must be a string")
        return String(value)
    end
end

escape(text) = HTTP.URIs.escapeuri(text)

"""
    build_request(client, op, args) -> (url, headers)

The address and headers an operation sends for its arguments (by name); `ArgumentError` for an argument the
contract does not allow. Nothing is sent.
"""
function build_request(client::Client, op::Operation, args::AbstractDict{Symbol})
    known = Set(p.name for p in op.params)
    op.body === nothing || push!(known, :body)
    for key in keys(args)
        key in known || throw(ArgumentError("$(op.name): no parameter $key"))
    end
    values = Dict{Symbol,String}()
    for param in op.params
        param.name == :body && continue
        value = get(args, param.name, nothing)
        value === nothing && param.name == :lang && (value = client.language)
        value === nothing && param.name == :image_aliases && (value = client.image_aliases)
        value isa AbstractVector && param.name == :image_aliases && (value = join(value, ","))
        if value === nothing
            param.required && throw(ArgumentError("$(op.name): $(param.name) is required"))
        else
            values[param.name] = param_text(op, param, value)
        end
    end
    path = join((s isa Symbol ? escape(values[s]) : s for s in op.segments), "/")
    headers = Pair{String,String}["Accept" => "application/json, application/problem+json",
                                  "User-Agent" => client.user_agent]
    client.token === nothing || isempty(client.token) || push!(headers, "Authorization" => "Bearer $(client.token)")
    query = String[]
    for param in op.params
        haskey(values, param.name) || continue
        if param.location == :query
            text = param.list ? values[param.name] : escape(values[param.name])
            push!(query, escape(param.wire) * "=" * text)
        elseif param.location == :header
            push!(headers, param.wire => values[param.name])
        end
    end
    url = client.base_url * "/" * path * (isempty(query) ? "" : "?" * join(query, "&"))
    return url, headers
end

function api_error(op::Operation, status::Int, meta::ResponseMeta, body::Vector{UInt8})
    text = String(copy(body))
    json = try
        JSON3.read(text)
    catch
        nothing
    end
    if json isa JSON3.Object && haskey(json, :code) && haskey(json, :title)
        text_of(name) = (v = get(json, name, nothing); v === nothing ? nothing : string(v))
        problem = try
            JSON3.read(text, Problem)
        catch
            nothing
        end
        return ApiError(op.id, status, text_of(:code), text_of(:title), text_of(:detail), text_of(:requestId),
                        retry_after(meta), problem, text, meta)
    end
    return ApiError(op.id, status, nothing, nothing, nothing, request_id(meta), retry_after(meta), nothing, text, meta)
end

"""
    request(client, op::Operation, args) -> Response

Runs an operation with its arguments by name (`Dict(:location_id => 2, :limit => 10)`): what every generated
function calls. Throws [`ApiError`](@ref), [`TransportError`](@ref) or `ArgumentError`; 304 is a [`Response`](@ref)
with [`isnotmodified`](@ref).
"""
function request(client::Client, op::Operation, args::AbstractDict{Symbol})
    filtered = Dict{Symbol,Any}(k => v for (k, v) in args if v !== nothing)
    url, headers = build_request(client, op, filtered)
    payload = nothing
    if op.body !== nothing
        given = get(filtered, :body, nothing)
        if given === nothing
            op.body_required && throw(ArgumentError("$(op.name): body is required"))
        else
            given isa AbstractDict || given isa op.body ||
                throw(ArgumentError("$(op.name): body must be a $(op.body) or a Dict"))
            payload = JSON3.write(given)
            push!(headers, "Content-Type" => "application/json")
        end
    end
    status, response_headers, body = try
        if payload === nothing
            client.transport(op.method, url, headers, client.timeout)
        else
            client.transport(op.method, url, headers, client.timeout, payload)
        end
    catch e
        throw(TransportError(op.id, e))
    end
    meta = ResponseMeta(status, response_headers)
    T = op.result
    status == 304 && return Response{T}(nothing, 304, meta, op.id)
    200 <= status < 300 || throw(api_error(op, status, meta, body))
    value = try
        JSON3.read(body, T)
    catch e
        throw(ApiError(op.id, status, "decode", "The answer is not the JSON of the contract", sprint(showerror, e),
                       request_id(meta), nothing, nothing, String(copy(body)), meta))
    end
    return Response{T}(value, status, meta, op.id)
end

request(client::Client, name::Union{Symbol,AbstractString}; args...) =
    request(client, operation(name), Dict{Symbol,Any}(args))

"""
    resolve(client, url_alias; options...) -> Content

The content at a URL alias (`"/about-us"`; `"/"` is the root of the siteaccess), with the keyword arguments of
[`resolve_path`](@ref). The alias is sent as `urlAlias` and as `path`: a current kernel takes `urlAlias` when both
are there, and an older one, which asks for `path`, still answers.
"""
resolve(client::Client, url_alias::AbstractString; options...) =
    resolve_path(client; options..., url_alias=url_alias, path=url_alias)

"""
    value(response::Response)

The value of an answer; throws [`NotModified`](@ref) when it is 304.
"""
function value(response::Response)
    isnotmodified(response) && throw(NotModified(response.operation, response.meta))
    return response.value
end

"""
    ChildIterator

What [`each_child`](@ref) answers: iterates every child of a location, page by page through the cursors.
"""
struct ChildIterator
    client::Client
    location_id::Int
    options::Dict{Symbol,Any}
end

"""
    each_child(client, location_id; options...) -> iterator of Content

Every child of a location, following the cursors page by page. The options are the keyword arguments of
[`list_children`](@ref) except `cursor` and `offset`.

```julia
for item in each_child(client, 2; limit=50)
    println(item.name)
end
```
"""
function each_child(client::Client, location_id::Integer; options...)
    opts = Dict{Symbol,Any}(options)
    (haskey(opts, :cursor) || haskey(opts, :offset)) && throw(ArgumentError("each_child: cursor and offset are its own"))
    return ChildIterator(client, location_id, opts)
end

Base.IteratorSize(::Type{ChildIterator}) = Base.SizeUnknown()
Base.eltype(::Type{ChildIterator}) = Content

function fetch_page(it::ChildIterator, cursor)
    args = copy(it.options)
    args[:location_id] = it.location_id
    cursor === nothing || (args[:cursor] = cursor)
    return value(request(it.client, operation(:list_children), args))
end

function Base.iterate(it::ChildIterator, state=nothing)
    page, index = state === nothing ? (fetch_page(it, nothing), 1) : state
    while index > length(page.items)
        (page.next_cursor === nothing || isempty(page.items)) && return nothing
        page, index = fetch_page(it, page.next_cursor), 1
    end
    return page.items[index], (page, index + 1)
end

"""
    children_table(page::ContentPage) -> Vector{NamedTuple}

The items of a page as rows (`id`, `name`, `class_identifier`, `location_id`, `url`, `published`, `modified`): a
table any Tables.jl sink takes, e.g. `DataFrame(children_table(page))`.
"""
function children_table(page::ContentPage)
    return [(id=item.id, name=item.name, class_identifier=item.class_identifier,
             location_id=item.location === nothing ? item.main_location_id : item.location.id,
             url=item.url, published=datetime(item.published), modified=datetime(item.modified))
            for item in page.items]
end

"""
    datetime(text) -> Union{Nothing,DateTime}

A date and time of the contract (ISO 8601 with an offset, `2026-12-01T08:00:00+00:00`) as a `DateTime` in UTC;
`nothing` for `nothing`.
"""
datetime(::Nothing) = nothing
function datetime(text::AbstractString)
    m = match(r"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(\.\d+)?(Z|[+-]\d{2}:?\d{2})?$", text)
    m === nothing && throw(ArgumentError("not an ISO 8601 date and time: $text"))
    local_time = DateTime(m.captures[1], dateformat"yyyy-mm-ddTHH:MM:SS")
    offset = m.captures[3]
    (offset === nothing || offset == "Z") && return local_time
    digits = replace(offset[2:end], ":" => "")
    minutes = parse(Int, digits[1:2]) * 60 + parse(Int, digits[3:4])
    return offset[1] == '+' ? local_time - Minute(minutes) : local_time + Minute(minutes)
end

"""
    field(content, name)

A field of a content by its attribute identifier (`content.fields[name]`), `nothing` when it is not there or null.
"""
field(content::Union{Content,ContentBase}, name::AbstractString) = get(content.fields, name, nothing)

end # module
