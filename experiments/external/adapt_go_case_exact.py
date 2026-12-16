from pathlib import Path
p = Path("spec/rfc7643_7.go")
original = p.read_text()
start = original.index('Name: "filter_case_exact"')
end = original.index('// Search with wrong case', start)
section = original[start:end]
old = '''_, resp := r.CreateTestResource(map[string]any{
\t\t\t\t\t"caseExactString": "CaSeExAcT",
\t\t\t\t})'''
new = '''resp, err := r.Client.Post("/TestResources", map[string]any{
\t\t\t\t\t"schemas": []string{"urn:example:scim:schemas:core:2.0:CaseExactFixture"},
\t\t\t\t\t"identifier": "scim-case-exact-" + RandomSuffix(),
\t\t\t\t\t"caseExactString": "CaSeExAcT",
\t\t\t\t})
\t\t\t\tr.RequireOK(err)
\t\t\t\tif id, ok := resp.Body["id"].(string); ok && resp.StatusCode == 201 {
\t\t\t\t\tr.Cleanup(func() { _, _ = r.Client.Delete("/TestResources/" + id) })
\t\t\t\t}'''
assert section.count(old) == 1
p.write_text(original[:start] + section.replace(old, new) + original[end:])
assert p.read_text().split('// Search with wrong case', 1)[1] == original.split('// Search with wrong case', 1)[1]
