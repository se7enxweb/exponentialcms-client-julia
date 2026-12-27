using Dates
using ExponentialCMS
using JSON3
using Test

const BASE = "https://www.example.com/api/content/v1"
const JSON_HEADERS = ["Content-Type" => "application/json"]

fixture(name) = read(joinpath(@__DIR__, "fixtures", name))

# A transport that records every request (url and headers; the methods and bodies apart) and answers with
# respond(url, headers) -> (status, headers, body).
mutable struct FakeTransport
    requests::Vector{Tuple{String,Vector{Pair{String,String}}}}
    methods::Vector{String}
    bodies::Vector{Union{Nothing,String}}
    respond::Function
end
FakeTransport(respond) = FakeTransport(Tuple{String,Vector{Pair{String,String}}}[], String[], Union{Nothing,String}[],
                                       respond)
function (t::FakeTransport)(method, url, headers, timeout, body=nothing)
    push!(t.requests, (url, headers))
    push!(t.methods, method)
    push!(t.bodies, body === nothing ? nothing : String(body))
    return t.respond(url, headers)
end

sent(headers, name) = (i = findfirst(p -> lowercase(first(p)) == lowercase(name), headers); i === nothing ? nothing : last(headers[i]))

@testset "ExponentialCMS" begin
    @testset "the contract" begin
        source = JSON3.read(read(joinpath(@__DIR__, "..", "schema", "SOURCE.json"), String))
        @test ExponentialCMS.SCHEMA_HASH == source.schemaHash
        contract = JSON3.read(read(joinpath(@__DIR__, "..", "schema", "exponential-core.openapi.json"), String))
        methods = ("get", "put", "post", "delete", "patch", "head", "options")
        @test length(ExponentialCMS.OPERATIONS) == sum(count(m -> String(m) in methods, keys(item)) for item in values(contract.paths))
        @test ExponentialCMS.operation("editorialLocationMove").method == "POST"
        @test ExponentialCMS.operation("editorialLocationMove").body_required
        for op in ExponentialCMS.OPERATIONS
            @test isdefined(ExponentialCMS, op.name)
            @test isdefined(ExponentialCMS, Symbol(op.name, :_response))
        end
        @test ExponentialCMS.operation("getContent").name == :get_content
        @test ExponentialCMS.SCHEMAS["Content"] === Content
        @test "not_found" in ExponentialCMS.ENUMS["ProblemCode"]
        @test ExponentialCMS.USER_AGENT == "exponentialcms-client-julia/0.0.2"
        @test_throws ArgumentError Client("ftp://example.com")
    end

    @testset "version, typed, with the headers" begin
        t = FakeTransport((url, h) -> (200, vcat(JSON_HEADERS, ["X-Exponential-Schema" => "89e87004e090",
                                                               "etag" => "\"v1\"", "X-Request-Id" => "r1"]),
                                        fixture("version.json")))
        client = Client(BASE; transport=t)
        response = get_version_response(client)
        v = response.value
        @test v isa Version
        @test v.kernel == "6.0.15stable"
        @test v.api_versions == [1]
        @test v.graphql.enabled
        @test v.graphql.sdl_url == "https://www.example.com/api/graphql/schema.graphql"
        @test v.openapi.hash == "89e87004e090"
        @test ExponentialCMS.schema_hash(response.meta) == "89e87004e090"
        @test ExponentialCMS.etag(response.meta) == "\"v1\""
        @test ExponentialCMS.request_id(response.meta) == "r1"
        @test !schema_matches(response.meta)
        @test t.requests[1][1] == "$BASE/version"
        @test sent(t.requests[1][2], "Accept") == "application/json, application/problem+json"
        @test sent(t.requests[1][2], "User-Agent") == ExponentialCMS.USER_AGENT
        @test sent(t.requests[1][2], "Authorization") === nothing
    end

    @testset "content with its translation and image aliases, free-form fields" begin
        t = FakeTransport((url, h) -> (200, JSON_HEADERS, fixture("content.json")))
        client = Client(BASE; transport=t, token="expk_test")
        content = get_content(client, 57; lang="ger-DE", image_aliases=["small", "large"])
        @test t.requests[1][1] == "$BASE/content/57?lang=ger-DE&imageAliases=small%2Clarge"
        @test sent(t.requests[1][2], "Authorization") == "Bearer expk_test"
        @test content isa Content
        @test content.name == "About us"
        @test content.class_identifier == "article"
        @test content.languages == ["eng-GB", "ger-DE"]
        @test ExponentialCMS.datetime(content.published) == DateTime(2026, 11, 2, 10, 15)
        @test content.location isa Location
        @test content.location.url_alias == "About-us"
        @test ExponentialCMS.field(content, "intro")["text"] == "Who we are."
        @test ExponentialCMS.field(content, "tags") == ["company", "team"]
        @test ExponentialCMS.field(content, "image") === nothing
        @test ExponentialCMS.field(content, "missing") === nothing
        @test ExponentialCMS.field(content, "rating") == 4.5
    end

    @testset "custom tags with tags in them" begin
        stored = JSON3.read(fixture("content.json")).fields.intro
        intro = JSON3.read(JSON3.write(stored), RichText)
        @test length(intro.custom_tags) == 1
        factbox = intro.custom_tags[1]
        @test factbox isa RichTextCustomTag
        @test factbox.name == "factbox"
        @test factbox.attributes[1].value == "Facts"
        @test factbox.attributes[2].value === nothing
        @test factbox.children isa Vector{RichTextCustomTag}
        @test factbox.children[1].name == "quote"
        @test factbox.children[1].text == "Said"
        @test factbox.children[1].children[1].name == "sub"
        @test isempty(factbox.children[1].children[1].children)
        @test JSON3.read(JSON3.write(intro)) == stored
    end

    @testset "the client's language and aliases are the defaults" begin
        t = FakeTransport((url, h) -> (200, JSON_HEADERS, fixture("content.json")))
        client = Client(BASE; transport=t, language="eng-GB", image_aliases="small")
        get_content_by_remote_id(client, "a b/c")
        @test t.requests[1][1] == "$BASE/content/remote/a%20b%2Fc?lang=eng-GB&imageAliases=small"
        resolve(client, "/About-us"; lang="ger-DE")
        @test t.requests[2][1] == "$BASE/resolve?urlAlias=%2FAbout-us&path=%2FAbout-us&lang=ger-DE&imageAliases=small"
        @test t.methods == ["GET", "GET"]
        @test t.bodies == [nothing, nothing]
    end

    @testset "list parameters are sent comma separated" begin
        t = FakeTransport((url, h) -> (200, JSON_HEADERS, Vector{UInt8}("{}")))
        client = Client(BASE; transport=t)
        access_check(client, ["content/read", "content/edit"])
        access_capabilities(client, [2, 59])
        @test t.requests[1][1] == "$BASE/access/check?functions=content%2Fread,content%2Fedit"
        @test t.requests[2][1] == "$BASE/access/capabilities?nodeIds=2,59"
        @test_throws ArgumentError access_capabilities(client, [2, "three"])
        @test length(t.requests) == 2
    end

    @testset "a POST sends its body as JSON" begin
        t = FakeTransport((url, h) -> (200, JSON_HEADERS,
                                        Vector{UInt8}("{\"status\":\"DONE\",\"contentId\":57,\"nodeId\":59,\"version\":null}")))
        client = Client(BASE; transport=t)
        result = editorial_location_move(client, 59, EditorialLocationMoveRequest(new_parent_node_id=2))
        @test result isa EditorialContentResult
        @test result.status == "DONE"
        @test result.node_id == 59
        @test result.version === nothing
        @test t.methods[1] == "POST"
        @test t.requests[1][1] == "$BASE/editorial/locations/59/move"
        @test sent(t.requests[1][2], "Content-Type") == "application/json"
        @test t.bodies[1] == "{\"newParentNodeId\":2}"
        editorial_location_move(client, 59, Dict("newParentNodeId" => 3))
        @test JSON3.read(t.bodies[2]).newParentNodeId == 3
        @test_throws MethodError editorial_location_move(client, 59)
        @test_throws ArgumentError ExponentialCMS.request(client, :editorial_location_move; node_id=59)
        @test length(t.requests) == 2
    end

    @testset "an optional body, and a problem answer to it" begin
        t = FakeTransport((url, h) -> (403, ["Content-Type" => "application/problem+json"],
                                        Vector{UInt8}("{\"type\":\"about:blank\",\"title\":\"Forbidden\",\"status\":403,\"code\":\"forbidden\"}")))
        client = Client(BASE; transport=t)
        e = try
            editorial_location_remove(client, 59; body=EditorialLocationRemoveRequest(move_to_trash=false))
            nothing
        catch err
            err
        end
        @test e isa ApiError
        @test e.status == 403
        @test e.code == "forbidden"
        @test isunauthorized(e)
        @test t.methods[1] == "DELETE"
        @test t.bodies[1] == "{\"moveToTrash\":false}"
        t2 = FakeTransport((url, h) -> (200, JSON_HEADERS, Vector{UInt8}("{}")))
        editorial_lock_acquire(Client(BASE; transport=t2), 57; body=EditorialLockAcquireRequest())
        @test t2.bodies[1] == "{}"
    end

    @testset "children with sort, order, classes, depth and the cursor" begin
        t = FakeTransport((url, h) -> (200, JSON_HEADERS, fixture("page.json")))
        client = Client(BASE; transport=t)
        page = list_children(client, 2; limit=2, cursor="abc", sort="PUBLISHED", order=:DESC, class="article,folder",
                             depth=2)
        @test t.requests[1][1] ==
              "$BASE/locations/2/children?limit=2&cursor=abc&sort=PUBLISHED&order=DESC&class=article%2Cfolder&depth=2"
        @test page isa ContentPage
        @test page.total == 42
        @test page.next_cursor == "ZXhwOjk="
        @test page.links.prev === nothing
        @test length(page.items) == 2
        image = page.items[1].fields["image"]
        @test image["variations"][1]["alias"] == "large"
        rows = children_table(page)
        @test length(rows) == 2
        @test rows[1].id == 57
        @test rows[2].name == "Second"
        @test rows[1].location_id == 59
        @test rows[1].published == DateTime(2026, 12, 4, 10)
    end

    @testset "each_child follows the cursors" begin
        first_page = fixture("page.json")
        last_page = let page = JSON3.read(first_page, Dict{String,Any})
            page["nextCursor"] = nothing
            Vector{UInt8}(JSON3.write(page))
        end
        t = FakeTransport((url, h) -> (200, JSON_HEADERS, occursin("cursor=", url) ? last_page : first_page))
        client = Client(BASE; transport=t)
        ids = [item.id for item in each_child(client, 2; limit=2)]
        @test ids == [57, 58, 57, 58]
        @test length(t.requests) == 2
        @test endswith(t.requests[2][1], "cursor=ZXhwOjk%3D")
        @test_throws ArgumentError each_child(client, 2; offset=3)
    end

    @testset "search and classes" begin
        t = FakeTransport((url, h) -> (200, JSON_HEADERS, fixture("page.json")))
        client = Client(BASE; transport=t)
        @test length(search(client, "team"; class="article", parent_location_id=2).items) == 2
        @test t.requests[1][1] == "$BASE/search?q=team&class=article&parentLocationId=2"
        classes = """{"items":[{"identifier":"article","name":"Article","description":null,"schema":"Article",
                     "graphqlType":"ArticleContent","container":false,"fields":[{"identifier":"title","name":"Title",
                     "description":null,"datatype":"ezstring","required":true,"translatable":true,"searchable":true}],
                     "itemsHref":"x"}],"schemaHash":"da5fb4df49c5"}"""
        t2 = FakeTransport((url, h) -> (200, JSON_HEADERS, Vector{UInt8}(classes)))
        list = list_classes(Client(BASE; transport=t2))
        @test list isa ContentClassList
        @test list.items[1].fields[1].datatype == "ezstring"
        @test list.items[1].fields[1].required
    end

    @testset "an error answer with problem details" begin
        t = FakeTransport((url, h) -> (404, ["Content-Type" => "application/problem+json"], fixture("not-found.json")))
        client = Client(BASE; transport=t)
        e = try
            get_content(client, 999)
            nothing
        catch err
            err
        end
        @test e isa ApiError
        @test e.status == 404
        @test e.code == "not_found"
        @test e.title == "Not found"
        @test e.detail == "No content with the id 999."
        @test e.request_id == "req-4711"
        @test e.problem isa Problem
        @test isnotfound(e)
        @test !isunauthorized(e)
        @test occursin("not_found", sprint(showerror, e))
    end

    @testset "rate limited, without problem details" begin
        t = FakeTransport((url, h) -> (429, ["Retry-After" => "7"], Vector{UInt8}("slow down")))
        e = try
            get_version(Client(BASE; transport=t))
            nothing
        catch err
            err
        end
        @test e isa ApiError
        @test israte_limited(e)
        @test e.retry_after == 7
        @test e.code === nothing
        @test e.body == "slow down"
    end

    @testset "not modified to a conditional request" begin
        t = FakeTransport((url, h) -> sent(h, "If-None-Match") == "\"c1\"" ? (304, ["ETag" => "\"c1\""], UInt8[]) :
                                       (200, vcat(JSON_HEADERS, ["ETag" => "\"c1\""]), fixture("content.json")))
        client = Client(BASE; transport=t)
        response = get_content_response(client, 57)
        @test !isnotmodified(response)
        again = get_content_response(client, 57; if_none_match=ExponentialCMS.etag(response.meta))
        @test isnotmodified(again)
        @test again.value === nothing
        @test_throws NotModified get_content(client, 57; if_none_match="\"c1\"")
    end

    @testset "arguments are checked before anything is sent" begin
        t = FakeTransport((url, h) -> (200, JSON_HEADERS, fixture("page.json")))
        client = Client(BASE; transport=t)
        @test_throws ArgumentError list_children(client, 2; limit=0)
        @test_throws ArgumentError list_children(client, 2; depth=11)
        @test_throws ArgumentError list_children(client, 2; sort="SIDEWAYS")
        @test_throws ArgumentError list_children(client, "2")
        @test_throws ArgumentError list_children(client, true)
        @test_throws ArgumentError ExponentialCMS.request(client, :list_children; location_id=2, colour="red")
        @test_throws ArgumentError ExponentialCMS.request(client, :list_children; limit=1)
        @test isempty(t.requests)
        @test ExponentialCMS.request(client, "listChildren"; location_id=2, limit=1).value.total == 42
    end

    @testset "no answer" begin
        client = Client(BASE; transport=(m, u, h, t) -> error("connection refused"))
        @test_throws TransportError get_version(client)
        t = FakeTransport((url, h) -> (200, JSON_HEADERS, Vector{UInt8}("<html>")))
        e = try
            get_version(Client(BASE; transport=t))
            nothing
        catch err
            err
        end
        @test e isa ApiError
        @test e.code == "decode"
    end

    @testset "datetime" begin
        @test ExponentialCMS.datetime("2026-12-01T08:00:00+02:00") == DateTime(2026, 12, 1, 6)
        @test ExponentialCMS.datetime("2026-12-01T08:00:00Z") == DateTime(2026, 12, 1, 8)
        @test ExponentialCMS.datetime("2026-12-01T08:00:00.5-0130") == DateTime(2026, 12, 1, 9, 30)
        @test ExponentialCMS.datetime(nothing) === nothing
        @test_throws ArgumentError ExponentialCMS.datetime("yesterday")
    end

    # HTTP.jl against the stand-in server (test/mock_server.py); EXPONENTIAL_INTEGRATION=0 leaves it out.
    python = Sys.which("python3")
    if python !== nothing && get(ENV, "EXPONENTIAL_INTEGRATION", "1") != "0"
        @testset "HTTP.jl against the stand-in server" begin
            port = 8000 + rand(100:999)
            server = run(pipeline(`$python $(joinpath(@__DIR__, "mock_server.py")) $port`; stdout=devnull,
                                  stderr=devnull); wait=false)
            try
                client = Client("http://127.0.0.1:$port/api/content/v1"; token="expk_x", timeout=10)
                ready = false
                for _ in 1:100
                    ready = try
                        get_version(client)
                        true
                    catch
                        false
                    end
                    ready && break
                    sleep(0.1)
                end
                @test ready
                response = get_content_response(client, 57; lang="eng-GB")
                @test response.value.name == "About us"
                @test ExponentialCMS.header(response.meta, "X-Seen-Query") == "lang=eng-GB"
                @test ExponentialCMS.header(response.meta, "X-Seen-Authorization") == "Bearer expk_x"
                @test ExponentialCMS.cache_tags(response.meta) == ["c57", "l59"]
                @test schema_matches(response.meta)
                @test_throws NotModified get_content(client, 57; if_none_match=ExponentialCMS.etag(response.meta))
                e = try
                    get_content(client, 999)
                    nothing
                catch err
                    err
                end
                @test e isa ApiError && isnotfound(e) && e.request_id == "req-4711"
                @test length(collect(Iterators.take(each_child(client, 2), 3))) == 3
                @test resolve(client, "/about-us").id == 57
                moved = editorial_location_move(client, 59, Dict("newParentNodeId" => 2))
                @test moved.status == "DONE" && moved.node_id == 59
                e = try
                    editorial_location_move(client, 59, Dict("newParentNodeId" => 3))
                    nothing
                catch err
                    err
                end
                @test e isa ApiError && e.status == 400 && e.code == "bad_request"
            finally
                kill(server)
            end
        end
    end
end
