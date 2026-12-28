import tempfile
import unittest
from pathlib import Path
from view_state import ViewState

class ViewStateTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.path = Path(self.directory.name) / 'context.json'
        self.view = ViewState(self.path)

    def test_source_changes_and_pause_preserves_view(self):
        self.view.after_command({'app': 'netflix'})
        self.assertEqual(self.view.after_command({'key': 'KEY_PAUSE'})['source'], 'netflix')
        state = self.view.after_command({'channel': '20'})
        self.assertEqual((state['source'], state['channel_requested'], state['basis']),
                         ('tv', '20', 'last_request'))

    def test_failed_switch_does_not_claim_target_source(self):
        self.view.select('tv')
        self.assertEqual(self.view.after_failure({'app': 'netflix'})['source'], 'unknown')

    def test_external_navigation_invalidates_context(self):
        for key in ('KEY_HOME', 'KEY_SOURCE', 'KEY_EXIT'):
            self.view.select('netflix')
            self.assertEqual(self.view.after_command({'key': key})['source'], 'unknown')
        self.view.select('screen')
        self.assertEqual(self.view.after_command({'key': 'KEY_RETURN'})['source'], 'unknown')

    def test_return_preserves_streaming_app_views(self):
        for source in ('netflix', 'youtube', 'primevideo'):
            before = self.view.after_command({'app': source})
            after = self.view.after_command({'key': 'KEY_RETURN'})
            self.assertEqual((after['source'], after['basis'], after['revision']),
                             (before['source'], before['basis'], before['revision']))
            failed = self.view.after_failure({'key': 'KEY_RETURN'})
            self.assertEqual((failed['source'], failed['basis'], failed['revision']),
                             (before['source'], before['basis'], before['revision']))

    def test_restored_context_is_labelled_as_saved(self):
        self.view.after_command({'app': 'youtube'})
        restored = ViewState(self.path).get()
        self.assertEqual((restored['source'], restored['basis']), ('youtube', 'restored'))

    def test_corrupt_state_falls_back_to_unknown(self):
        self.path.write_text('null', encoding='utf-8')
        self.assertEqual(ViewState(self.path).get()['source'], 'unknown')

    def test_channel_up_does_not_invent_channel_number(self):
        self.view.after_command({'channel': '20'})
        self.assertIsNone(self.view.after_command({'key': 'KEY_CHUP'})['channel_requested'])

    def test_tv_request_changes_view(self):
        self.view.select('netflix')
        self.assertEqual(self.view.after_command({'key': 'KEY_TV'})['source'], 'tv')

    def test_pc_switch_and_volume_preserves_hdmi_context(self):
        self.assertEqual(self.view.after_command({'source': 'pc'})['source'], 'pc')
        self.assertEqual(self.view.after_command({'volume': 2})['source'], 'pc')
        self.assertEqual(self.view.after_failure({'source': 'pc'})['source'], 'unknown')

    def test_screen_button_selects_network_screen_and_keeps_volume_context(self):
        self.assertEqual(self.view.after_command({'screen': 'open'})['source'], 'screen')
        self.assertEqual(self.view.after_command({'volume': 2})['source'], 'screen')
        self.assertEqual(self.view.after_failure({'screen': 'open'})['source'], 'unknown')

    def test_power_request_invalidates_source(self):
        self.view.select('netflix')
        self.assertEqual(self.view.after_command({'power': 'off'})['source'], 'unknown')

    def test_power_on_defaults_to_antenna_without_guessing_channel(self):
        self.view.select('netflix')
        state = self.view.after_command({'power': 'on'})
        self.assertEqual((state['source'], state['basis'], state['channel_requested']),
                         ('tv', 'power_on_default', None))
        self.assertEqual(self.view.after_failure({'power': 'on'})['source'], 'unknown')

    def test_sync_live_updates_context_from_real_tv_telemetry(self):
        # Standby keeps current context without overwriting.
        self.view.select('netflix', 'last_request')
        self.assertEqual(self.view.sync_live(False, None, False)['source'], 'netflix')

        # Active foreground app reported by TV REST API is authoritative.
        state = self.view.sync_live(True, 'youtube', False)
        self.assertEqual((state['source'], state['basis']), ('youtube', 'tv_verified'))

        # Screen sharing active overrides to 'screen'.
        state = self.view.sync_live(True, 'youtube', True)
        self.assertEqual((state['source'], state['basis']), ('screen', 'tv_verified'))

        # TV online with no streaming app visible returns from app/screen to 'tv'.
        state = self.view.sync_live(True, None, False)
        self.assertEqual((state['source'], state['basis']), ('tv', 'tv_verified'))

        # Manual 'unknown' ('Tutti i comandi') is preserved while no app is foregrounded.
        self.view.select('unknown', 'manual')
        state = self.view.sync_live(True, None, False)
        self.assertEqual((state['source'], state['basis']), ('unknown', 'manual'))

    def test_sync_live_preserves_primevideo_when_tv_does_not_report_it(self):
        # Prime Video on UE49KS7000 reports running=false, visible=false even when foregrounded.
        launched = self.view.after_command({'app': 'primevideo'})
        self.assertEqual((launched['source'], launched['basis']), ('primevideo', 'last_request'))

        # Repeated live status polls with active_app=None must keep Prime Video mode.
        synced = self.view.sync_live(True, None, False)
        self.assertEqual((synced['source'], synced['basis'], synced['revision']),
                         ('primevideo', 'last_request', launched['revision']))

        # Manual selection of Prime Video also survives status polling.
        manual = self.view.select('primevideo', 'manual')
        self.assertEqual(self.view.sync_live(True, None, False)['source'], 'primevideo')
        self.assertEqual(self.view.sync_live(True, None, False)['revision'], manual['revision'])

        # Switching to a verifiable app, screen sharing, or TV/exit updates normally.
        self.assertEqual(self.view.sync_live(True, 'netflix', False)['source'], 'netflix')
        self.view.after_command({'app': 'primevideo'})
        self.assertEqual(self.view.sync_live(True, None, True)['source'], 'screen')
        self.view.after_command({'app': 'primevideo'})
        self.view.after_command({'key': 'KEY_EXIT'})
        self.assertEqual(self.view.sync_live(True, None, False)['source'], 'tv')

    def test_sync_live_respects_cold_start_grace_for_verifiable_apps(self):
        self.view.after_command({'app': 'netflix'})
        # Immediately after launch, cold-starting Netflix should not flicker back to tv.
        self.assertEqual(self.view.sync_live(True, None, False)['source'], 'netflix')
        # Once TV confirms Netflix is visible, basis upgrades to tv_verified.
        verified = self.view.sync_live(True, 'netflix', False)
        self.assertEqual((verified['source'], verified['basis']), ('netflix', 'tv_verified'))
        # Once Netflix closes on TV (active_app drops to None), immediately return to tv.
        exited = self.view.sync_live(True, None, False)
        self.assertEqual((exited['source'], exited['basis']), ('tv', 'tv_verified'))

if __name__ == '__main__':
    unittest.main()
