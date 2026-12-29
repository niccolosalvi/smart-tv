"""Exercise accepted HTTP commands with mocked transport: no TV side effects."""
import json
import tempfile
import threading
import unittest
import urllib.request
import urllib.error
import os
from pathlib import Path
from unittest.mock import Mock, patch
from http.server import ThreadingHTTPServer

_runtime = tempfile.TemporaryDirectory()
with patch.dict(os.environ, {'LOCALAPPDATA': _runtime.name}):
    import server
from view_state import ViewState


class CommandTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.http = ThreadingHTTPServer(('127.0.0.1', 0), server.Handler)
        cls.thread = threading.Thread(target=cls.http.serve_forever, daemon=True)
        cls.thread.start()
        cls.base = 'http://127.0.0.1:' + str(cls.http.server_port)

    @classmethod
    def tearDownClass(cls):
        cls.http.shutdown()
        cls.http.server_close()
        cls.thread.join()

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.transport = Mock()
        self.transport.send.return_value = {'status': 'sent'}
        self.transport.switch_to_pc.return_value = {'status': 'sent'}
        self.transport.open_screen.return_value = {'status': 'sent'}
        self.transport.close_screen.return_value = {'status': 'sent'}
        self.transport.search_youtube.return_value = {'status': 'sent', 'transport': 'dial'}
        self.transport.play_youtube_url.return_value = {'status': 'sent', 'transport': 'rest+ws+dial'}
        self.transport.set_volume.return_value = {'status': 'sent', 'transport': 'upnp', 'verified': True}
        self.transport.seek_youtube.return_value = {'status': 'sent', 'transport': 'lounge', 'seconds': 390}
        for name, value in [('remote', self.transport),
                            ('view', ViewState(Path(folder.name)/'view.json'))]:
            p = patch.object(server, name, value)
            p.start()
            self.addCleanup(p.stop)

    def test_host_validation_tracks_socket_address_after_network_change(self):
        handler = object.__new__(server.Handler)
        handler.server = Mock(server_port=8765, http_port=8765)
        handler.connection = Mock()
        handler.headers = {'Host': '198.51.100.20:8765'}
        handler.connection.getsockname.return_value = ('198.51.100.20', 8765)
        self.assertTrue(handler.valid_host())
        handler.connection.getsockname.return_value = ('198.51.100.21', 8765)
        self.assertFalse(handler.valid_host())
        handler.headers['Host'] = '198.51.100.21:8765'
        self.assertTrue(handler.valid_host())
        handler.headers['Host'] = 'attacker.example:8765'
        self.assertFalse(handler.valid_host())
        handler.headers['Host'] = 'localhost:8765'
        self.assertFalse(handler.valid_host())
        handler.connection.getsockname.return_value = ('127.0.0.1', 8765)
        self.assertTrue(handler.valid_host())

    def post(self, payload):
        request = urllib.request.Request(self.base + '/api/command',
            data=json.dumps(payload).encode(), headers={
                'Content-Type': 'application/json', 'X-Remote-Key': server.CSRF})
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        try:
            response = opener.open(request, timeout=5)
        except urllib.error.HTTPError as exc:
            response = exc
        with response:
            return response.status, json.load(response)

    def test_volume_click_is_one_request_with_two_steps(self):
        code, data = self.post({'volume': -2})
        self.assertEqual(code, 200)
        self.transport.send.assert_called_once_with(['KEY_VOLDOWN']*2, 'volume:-2')
        self.assertEqual(data['status'], 'sent')

    def test_absolute_volume_uses_dedicated_transport_and_keeps_context(self):
        server.view.select('netflix')
        code, data = self.post({'volume_level': 20})
        self.assertEqual(code, 200)
        self.transport.set_volume.assert_called_once_with(20)
        self.transport.send.assert_not_called()
        self.assertTrue(data['verified'])
        self.assertEqual(data['context']['source'], 'netflix')

    def test_absolute_volume_rejects_out_of_range_and_coercion(self):
        for value in [-1, 51, 100, True, '20', 20.0, None, []]:
            code, _ = self.post({'volume_level': value})
            self.assertEqual(code, 400, value)
        self.transport.set_volume.assert_not_called()

    def test_absolute_volume_failure_is_reported(self):
        self.transport.set_volume.side_effect = RuntimeError('URLError')
        code, data = self.post({'volume_level': 20})
        self.assertEqual(code, 502)
        self.assertEqual(data['error'], 'URLError')

    def test_youtube_search_selects_context_without_sending_navigation_keys(self):
        server.view.select('tv')
        code, data = self.post({'youtube_search': 'Caffè & musica'})
        self.assertEqual(code, 200)
        self.assertEqual(data['context']['source'], 'youtube')
        self.transport.search_youtube.assert_called_once_with('Caffè & musica')
        self.transport.send.assert_not_called()
        self.transport.launch_app.assert_not_called()

    def test_invalid_query_is_rejected_before_transport(self):
        for value in ['', ' ', 'hello\nworld', 'a' * 129, None, [], 12, {'q': 'cat'}]:
            self.assertEqual(self.post({'youtube_search': value})[0], 400)
        self.assertEqual(self.post({'youtube_search': 'cat', 'app': 'youtube'})[0], 400)
        self.transport.search_youtube.assert_not_called()

    def test_busy_server_rejects_search_without_sending(self):
        with server.busy:
            self.assertEqual(self.post({'youtube_search': 'cat'})[0], 409)
        self.transport.search_youtube.assert_not_called()

    def test_failed_search_is_not_retried_or_reported_as_success(self):
        self.transport.search_youtube.side_effect = RuntimeError('OSError')
        code, data = self.post({'youtube_search': 'cat'})
        self.assertEqual(code, 502)
        self.transport.search_youtube.assert_called_once()
        self.assertEqual(data['error'], 'OSError')
        self.assertEqual(data['context']['source'], 'unknown')

    def test_largest_supported_unicode_query_fits_request_limit(self):
        self.assertEqual(self.post({'youtube_search': '🎵' * 128})[0], 200)

    def test_youtube_url_validates_and_dispatches_to_remote(self):
        server.view.select('tv')
        code, data = self.post({'youtube_url': 'https://youtu.be/dQw4w9WgXcQ'})
        self.assertEqual(code, 200)
        self.assertEqual(data['context']['source'], 'youtube')
        self.transport.play_youtube_url.assert_called_once_with('https://youtu.be/dQw4w9WgXcQ')
        for bad in ['', 'https://evil.example/watch?v=dQw4w9WgXcQ', 123, None]:
            self.assertEqual(self.post({'youtube_url': bad})[0], 400)
        self.assertEqual(self.transport.play_youtube_url.call_count, 1)

    def test_youtube_seek_validates_and_dispatches_to_remote(self):
        server.view.select('tv')
        code, data = self.post({'youtube_seek': 390})
        self.assertEqual(code, 200)
        self.assertEqual(data['context']['source'], 'youtube')
        self.transport.seek_youtube.assert_called_once_with(390)
        for bad in [-1, 86401, True, '390', None, []]:
            self.assertEqual(self.post({'youtube_seek': bad})[0], 400)
        self.assertEqual(self.transport.seek_youtube.call_count, 1)

    def test_pc_switch_selects_pc_context(self):
        code, data = self.post({'source': 'pc'})
        self.assertEqual(code, 200)
        self.transport.switch_to_pc.assert_called_once_with()
        self.assertEqual(data['context']['source'], 'pc')

    def test_failed_hdmi_switch_does_not_claim_pc(self):
        self.transport.switch_to_pc.side_effect = RuntimeError('ConnectionError')
        code, data = self.post({'source': 'pc'})
        self.assertEqual(code, 502)
        self.assertEqual(data['context']['source'], 'unknown')
        self.transport.switch_to_pc.assert_called_once()

    def test_busy_server_rejects_double_step_without_sending(self):
        with server.busy:
            code, data = self.post({'volume': 2})
        self.assertEqual(code, 409)
        self.transport.send.assert_not_called()

    def test_screen_button_opens_only_server_selected_receiver(self):
        receiver = 'http://198.51.100.20:8765/screen'
        with patch.object(server, 'sharing', Mock(port=8767, viewer=None)), \
                patch.object(server.Handler, 'screen_url', return_value=receiver):
            code, data = self.post({'screen': 'open'})
        self.assertEqual(code, 200)
        self.transport.open_screen.assert_called_once_with(receiver)
        self.assertEqual(data['context']['source'], 'screen')
        self.transport.launch_app.assert_not_called()

    def test_screen_action_refuses_custom_urls_and_unavailable_relay(self):
        for payload in [{'screen': 'http://evil.example'}, {'screen': []},
                        {'screen': 'open', 'url': 'http://evil.example'}]:
            self.assertEqual(self.post(payload)[0], 400)
        with patch.object(server, 'sharing', None):
            self.assertEqual(self.post({'screen': 'open'})[0], 503)
        self.transport.open_screen.assert_not_called()

    def test_stop_closes_relay_and_browser_and_invalidates_source(self):
        relay=Mock(port=8767, viewer=None)
        with patch.object(server,'sharing',relay):
            code,data=self.post({'screen':'stop'})
        self.assertEqual(code,200)
        relay.end_session.assert_called_once()
        self.transport.close_screen.assert_called_once()
        self.assertEqual(data['context']['source'],'unknown')

    def test_screen_failure_invalidates_context_and_does_not_retry(self):
        self.transport.open_screen.side_effect = RuntimeError('ConnectionError')
        with patch.object(server, 'sharing', Mock(port=8767, viewer=None)), \
                patch.object(server.Handler, 'screen_url', return_value='http://198.51.100.20:8765/screen'):
            code, data = self.post({'screen': 'open'})
        self.assertEqual(code, 502)
        self.assertEqual(data['context']['source'], 'unknown')
        self.transport.open_screen.assert_called_once()

    def test_receiver_url_tracks_lan_socket_and_resolves_loopback_via_tv_route(self):
        handler = object.__new__(server.Handler)
        handler.connection = Mock()
        handler.server = Mock(server_port=8765, http_port=8765)
        handler.connection.getsockname.return_value = ('198.51.100.20', 8765)
        self.assertEqual(handler.screen_url(), 'http://198.51.100.20:8765/screen')
        handler.connection.getsockname.return_value = ('127.0.0.1', 8765)
        with patch.object(server.socket, 'socket') as factory:
            route = factory.return_value.__enter__.return_value
            route.getsockname.return_value = ('198.51.100.21', 1234)
            self.assertEqual(handler.screen_url(), 'http://198.51.100.21:8765/screen')
            route.connect.assert_called_once_with((server.HOST, server.PORT))

    def test_return_in_streaming_app_sends_key_without_changing_view(self):
        for app in ('netflix', 'youtube', 'primevideo'):
            self.transport.send.reset_mock()
            server.view.select(app)
            before = server.view.get()
            code, data = self.post({'key': 'KEY_RETURN'})
            self.assertEqual(code, 200)
            self.transport.send.assert_called_once_with(['KEY_RETURN'], 'KEY_RETURN')
            self.assertEqual(data['context']['source'], app)
            self.assertEqual(data['context']['revision'], before['revision'])

    def test_palinsesto_page_and_full_epg_endpoint(self):
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        with opener.open(self.base + '/palinsesto', timeout=5) as res:
            html = res.read().decode('utf-8')
            self.assertEqual(res.status, 200)
            self.assertIn(server.CSRF, html)
            self.assertIn('/api/epg/full', html)
        with opener.open(self.base + '/api/epg/full?day=2026-12-18', timeout=5) as res:
            data = json.load(res)
            self.assertEqual(res.status, 200)
            self.assertEqual(data['selected_day'], '2026-12-18')
            self.assertEqual(len(data['channels']), 45)
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            opener.open(self.base + '/api/epg/full?day=bad', timeout=5)
        self.assertEqual(ctx.exception.code, 400)
