# Changelog

## Unreleased

- Updated: The client is generated from the kernel's core contract at schema `2d23bd247fa3`: `RichText` carries its
  custom tags as data (`custom_tags`: name, attributes, text and the tags inside).
- Added: The generator knows a schema that holds a list of itself: `RichTextCustomTag.children` is a
  `Vector{RichTextCustomTag}`.

## 0.0.2

- Updated: The client is generated from the kernel's core contract `share/api/exponential-core.openapi.json`
  (schema `32822b8b68a6`, published by se7enxweb/exponential since `d867300022`, before `da5fb4df49c5`), the read API with the editorial, media and access feature sets. The scripts take
  `CONTRACT=core|extended` (default core).
- Added: The operations of the editorial, media and access feature sets: drafts, versions, diff, locks, locations,
  translations, approval, scheduling, preview tokens, uploads, image aliases and focal points, access checks.
- Updated: `GET /resolve` takes `urlAlias`; `path` is deprecated and still accepted.
- Updated: `Content` is one object schema instead of an `allOf`, every cacheable GET takes `If-None-Match`, and eztags
  fields carry `<field>_tags`.
- Added: Every operation of the contract is a function, POST, PUT, PATCH and DELETE too: `Operation` carries the HTTP method and the request body; a required body is the argument after the parameters, an optional one the keyword `body`; a body is the generated struct of its schema (its `nothing` fields are left out) or a `Dict`, sent as `application/json`. A transport of your own gets the body as a fifth argument.
- Added: List parameters (`style: form, explode: false`) take a vector and are sent comma separated; a `oneOf` of several shapes or a list of several types is `Any`; validation keywords are read and left to the API.
- Added: `resolve(client, alias)` sends the alias as `urlAlias` and as `path`, which kernels from before `urlAlias` require; the stand-in server of the integration tests expects both, and answers a POST with a body.
- Updated: `Content` is its own struct (no longer an alias of `ContentBase`). Version 0.0.2 in Project.toml and `CLIENT_VERSION`. The Contract workflow authenticates the kernel API call with the workflow token, and a run dispatched on a branch commits the regenerated client to that branch.

## 0.0.1

- Added: The Julia client of the content REST API `/api/content/v1`, generated from the kernel's core contract
  (OpenAPI 3.1, schema da5fb4df49c5): a typed struct for every schema, read with JSON3 and StructTypes, and a function
  for every operation, with its arguments checked against the contract before anything is sent.
- Added: Julia 1.10 and later on HTTP.jl, with a transport of your own as an option; errors with the RFC 9457 problem
  details of the API and `Retry-After`, 304 to `If-None-Match` as `NotModified`, and the headers of an answer (ETag,
  schema hash, cache tags, request id).
- Added: `each_child` iterates the children of a location through the cursors; `children_table` makes rows of a page
  for DataFrames.jl or any Tables.jl sink.
- Added: CI validates the contract, checks that the generated client is current, runs the tests on the current Julia
  and the long-term support release (with HTTP.jl against a stand-in server) and builds the Documenter manual; the
  Contract workflow regenerates the client from the kernel's current contract and opens a pull request; the Release
  workflow publishes a tag as a GitHub release.
