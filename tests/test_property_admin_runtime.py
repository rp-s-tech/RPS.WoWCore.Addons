"""Exercise the GM editor with the real property client and stubbed server replies."""
import lua_runtime as runtime


class PropertyAdminRuntime(runtime.LuaRuntimeCase):
    def run_scenario(self, name):
        fixture = runtime.ROOT / "Addons/tests/fixtures/property_admin.lua"
        self.run_lua("ROOT=[[" + runtime.ROOT.as_posix() + "]]\nassert(loadfile([[" +
                     fixture.as_posix() + "]]))('" + name + "')")

    def test_create_bind_publish_conflict_permissions_and_close(self):
        self.run_scenario("legacy")

    def test_apartment_and_starting_home_have_no_recurring_charge(self):
        self.run_scenario("one_time")

    def test_regular_terms_checked_before_publication(self):
        self.run_scenario("maintenance")

    def test_second_address_preserves_template_and_gets_a_new_unit_id(self):
        self.run_scenario("another")

    def test_routes_alone_cannot_change_commercial_terms(self):
        self.run_scenario("no_finance")

    def test_feature_disabled_never_converts_an_existing_apartment(self):
        self.run_scenario("disabled")

    def test_feature_disabled_prevents_route_changes_on_secondary_address(self):
        self.run_scenario("disabled_address")

    def test_unknown_status_keeps_the_listing_read_only(self):
        self.run_scenario("unknown")

    def test_stale_confirmation_cannot_overwrite_a_newer_revision(self):
        self.run_scenario("stale")

    def test_owned_unit_is_read_only_even_for_a_finance_gm(self):
        self.run_scenario("owned")

    def test_reserved_apartment_can_repair_a_route_but_cannot_be_relisted(self):
        self.run_scenario("parked")
