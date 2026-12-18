# Builds the manual: julia --project=docs -e 'using Pkg; Pkg.develop(PackageSpec(path=pwd())); Pkg.instantiate()'
# and then julia --project=docs docs/make.jl (the result is docs/build/).
using Documenter
using ExponentialCMS

makedocs(;
    sitename="ExponentialCMS.jl",
    modules=[ExponentialCMS],
    repo=Remotes.GitHub("se7enxweb", "exponentialcms-client-julia"),
    format=Documenter.HTML(; prettyurls=get(ENV, "CI", nothing) == "true"),
    pages=["Home" => "index.md", "Reference" => "reference.md", "Types" => "types.md", "Operations" => "operations.md"],
)
