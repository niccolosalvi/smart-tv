import json
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import Mock, patch, call
import power_control
from power_control import magic_packet, normalize_mac, power_off, wake, wake_mac, wake_targets
from remote import Remote

class PowerTests(unittest.TestCase):
    def test_magic_packet_contains_exact_target_repetitions(self):
        mac = bytes.fromhex('001122aabbcc')
        self.assertEqual(magic_packet('00:11:22:AA:BB:CC'), b'\xff'*6 + mac*16)
        self.assertEqual(len(magic_packet('001122aabbcc')), 102)

    def test_invalid_mac_cannot_generate_packet(self):
        for value in ('000000000000', None, 'bad', '00:11:22:33:44:ZZ'):
            with self.assertRaises(ValueError):
                normalize_mac(value)

    def test_wake_targets_include_broadcast_subnet_and_unicast_ports_9_and_7(self):
        targets = wake_targets('192.168.1.74', '192.168.1.28', broadcast='192.168.1.255')
        self.assertEqual(targets, [
            ('255.255.255.255', 9), ('255.255.255.255', 7),
            ('192.168.1.255', 9), ('192.168.1.255', 7),
            ('192.168.1.28', 9), ('192.168.1.28', 7),
        ])
        self.assertEqual(
            wake_targets('192.168.1.74', '255.255.255.255', broadcast='255.255.255.255'),
            [('255.255.255.255', 9), ('255.255.255.255', 7)],
        )

    def test_wake_mac_does_not_recurse_when_cache_missing(self):
        with tempfile.TemporaryDirectory() as folder:
            mac_file = Path(folder) / 'wake-config.json'
            with patch.object(power_control, 'MAC_FILE', mac_file), \
                 patch.object(power_control, 'HOST', '192.168.1.28'), \
                 patch.object(power_control, 'device_info', return_value={'wifiMac': 'E4:7D:BD:36:B5:B1'}) as info:
                self.assertEqual(wake_mac(), 'e47dbd36b5b1')
                info.assert_called_once()
                saved = json.loads(mac_file.read_text(encoding='utf-8'))
                self.assertEqual(saved, {'host': '192.168.1.28', 'mac': 'e47dbd36b5b1'})

    @patch('power_control.prepare_wake')
    @patch('power_control.is_tv_online', return_value=True)
    @patch('power_control.socket.socket')
    @patch('power_control.record', side_effect=lambda *a, **kw: {'status': a[2], **kw})
    def test_wake_skips_packets_when_tv_already_online(self, record, sock_cls, online, prepare):
        result = wake()
        self.assertEqual(result['status'], 'already_online')
        self.assertTrue(result['verified'])
        self.assertTrue(result['already_online'])
        sock_cls.assert_not_called()
        prepare.assert_called_once()

    @patch('power_control.wake_mac', return_value='e47dbd36b5b1')
    @patch('power_control.wake_targets', return_value=[('255.255.255.255', 9), ('192.168.1.28', 9)])
    @patch('power_control.is_tv_online', return_value=False)
    @patch('power_control._wait_for_tv', side_effect=[False, True])
    @patch('power_control.socket.socket')
    @patch('power_control.record', side_effect=lambda *a, **kw: {'status': a[2], **kw})
    def test_wake_retries_multi_target_and_stops_when_tv_responds(self, record, sock_cls, wait_tv, online, targets, mac):
        sock = sock_cls.return_value.__enter__.return_value
        sock.getsockname.return_value = ('192.168.1.74', 12345)
        result = wake()
        self.assertEqual(result['status'], 'online')
        self.assertTrue(result['verified'])
        self.assertEqual(result['waves'], 2)
        self.assertEqual(result['packets'], 4)
        self.assertEqual(wait_tv.call_count, 2)
        self.assertEqual(sock.sendto.call_count, 4)

    @patch('power_control.wake_mac', return_value='e47dbd36b5b1')
    @patch('power_control.wake_targets', return_value=[('255.255.255.255', 9), ('192.168.1.28', 9)])
    @patch('power_control.is_tv_online', return_value=False)
    @patch('power_control._wait_for_tv', return_value=False)
    @patch('power_control.socket.socket')
    @patch('power_control.record', side_effect=lambda *a, **kw: {'status': a[2], **kw})
    def test_wake_reports_unconfirmed_after_all_waves_without_key_power(self, record, sock_cls, wait_tv, online, targets, mac):
        sock = sock_cls.return_value.__enter__.return_value
        sock.getsockname.return_value = ('192.168.1.74', 12345)
        sock.sendto.side_effect = [OSError('blocked'), None, None, None, None, None]
        result = wake()
        self.assertEqual(result['status'], 'sent')
        self.assertFalse(result['verified'])
        self.assertEqual(result['waves'], 3)
        self.assertEqual(result['packets'], 5)

    @patch('power_control.prepare_wake')
    @patch('power_control.time.sleep')
    @patch('power_control.record', return_value={'status': 'sent'})
    def test_off_uses_one_short_press_and_release(self, record, sleep, prepare):
        remote = Remote.__new__(Remote)
        remote.lock = threading.Lock()
        remote.tv = Mock()
        remote.tv.is_alive.return_value = True
        power_off(remote)
        self.assertEqual(remote.tv.send_key.call_args_list, [
            call('KEY_POWER', cmd='Press', key_press_delay=0.2),
            call('KEY_POWER', cmd='Release', key_press_delay=0.2)])
        remote.tv.close.assert_called_once()

if __name__ == '__main__':
    unittest.main()
