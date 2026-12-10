"""Test-only fixture repair for scim2-tester 0.6.6's generated Group members.

No request rewriting, response rewriting, checker filtering or status overrides.
Use only on an isolated synthetic test directory; creates and deletes users.
"""
from contextlib import contextmanager
from importlib.metadata import version
from scim2_tester import filling
from scim2_tester.checkers import patch_add, patch_replace

GROUP = "urn:ietf:params:scim:schemas:core:2.0:Group"
USER = "urn:ietf:params:scim:schemas:core:2.0:User"


@contextmanager
def valid_group_members(events):
    if version("scim2-tester") != "0.6.6":
        raise RuntimeError("Review fixture adapter before changing tester version")
    original = filling.fix_reference_values

    def repair_members(context, members):
        for member in members:
            previous = member.value
            if not previous:
                continue
            if any(resource.id == previous and USER in (resource.schemas or [])
                   for resource in context.resource_manager.resources):
                continue
            model = context.client.get_resource_model("User")
            if model is None:
                raise RuntimeError("Discovered User model required for Group fixtures")
            resource = context.resource_manager.create_and_register(model)
            if not resource.id:
                raise RuntimeError("SCIM fixture creation returned no id")
            member.value = resource.id
            events.append({"generated_member_id": previous, "created_user_id": resource.id})

    def repair(context, obj):
        original(context, obj)
        if GROUP in (getattr(obj, "schemas", None) or []):
            repair_members(context, getattr(obj, "members", None) or [])

    # PATCH add/replace generate a standalone members value rather than a
    # Group resource. Wrap those two generator aliases only, before assertions.
    original_add = patch_add.generate_random_value
    original_replace = patch_replace.generate_random_value

    def wrap_generator(generate):
        def generate_valid(context, path, *args, **kwargs):
            value = generate(context, path, *args, **kwargs)
            if str(path) == "members" and getattr(path.resolve().target_model, "__schema__", None) == GROUP:
                repair_members(context, value or [])
            return value
        return generate_valid

    filling.fix_reference_values = repair
    patch_add.generate_random_value = wrap_generator(original_add)
    patch_replace.generate_random_value = wrap_generator(original_replace)
    try:
        yield
    finally:
        filling.fix_reference_values = original
        patch_add.generate_random_value = original_add
        patch_replace.generate_random_value = original_replace
