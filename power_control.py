"""Power controls. Wake configuration is stored outside the checkout."""
import ipaddress
import json
import re
import socket
import struct
import time
import urllib.request
from remote import HOST, STATE, record
from diagnostics import timeline

MAC_FILE = STATE / 'wake-config.json'
WAKE_PORTS = (9, 7)
WAKE_WAVE_WAITS = (2.0, 2.0, 4.0)
WAKE_POLL_INTERVAL = 0.5
WAKE_PROBE_TIMEOUT = 0.8

def normalize_mac(value):
    compact = str(value).replace(':', '').replace('-', '')
    if not re.fullmatch(r'[0-9a-fA-F]{12}', compact) or int(compact, 16) == 0:
        raise ValueError('Indirizzo MAC non valido')
    return compact.lower()

def device_info(timeout=2):
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    with opener.open(f'http://{HOST}:8001/api/v2/', timeout=timeout) as response:
        return json.load(response).get('device', {})

def is_tv_online(timeout=WAKE_PROBE_TIMEOUT):
    try:
        return isinstance(device_info(timeout=timeout), dict)
    except Exception:
        return False

def _save_wake_mac(data):
    mac = normalize_mac(data.get('wifiMac'))
    MAC_FILE.write_text(json.dumps({'host': HOST, 'mac': mac}), encoding='utf-8')
    return mac

def prepare_wake():
    data = device_info()
    _save_wake_mac(data)
    return {'configured': True, 'network_type': data.get('networkType')}

def wake_mac():
    try:
        saved = json.loads(MAC_FILE.read_text(encoding='utf-8'))
        if saved.get('host') == HOST:
            return normalize_mac(saved['mac'])
    except (OSError, ValueError, KeyError, AttributeError, TypeError):
        pass
    return _save_wake_mac(device_info())

def magic_packet(mac):
    return b'\xff' * 6 + bytes.fromhex(normalize_mac(mac)) * 16

def subnet_broadcast(local_ip):
    """Return the directed IPv4 broadcast address for local_ip, if determinable."""
    try:
        addr = ipaddress.IPv4Address(local_ip)
    except ValueError:
        return None
    if addr.is_loopback:
        return None
    try:
        import fcntl
        SIOCGIFADDR = 0x8915
        SIOCGIFBRDADDR = 0x8919
        SIOCGIFNETMASK = 0x891B
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            for _, name in socket.if_nameindex():
                ifreq = struct.pack('256s', name[:15].encode('ascii', 'ignore'))
                try:
                    iface_ip = socket.inet_ntoa(fcntl.ioctl(sock.fileno(), SIOCGIFADDR, ifreq)[20:24])
                except OSError:
                    continue
                if iface_ip != local_ip:
                    continue
                try:
                    brd = socket.inet_ntoa(fcntl.ioctl(sock.fileno(), SIOCGIFBRDADDR, ifreq)[20:24])
                    if brd and brd != '0.0.0.0':
                        return brd
                except OSError:
                    pass
                mask = socket.inet_ntoa(fcntl.ioctl(sock.fileno(), SIOCGIFNETMASK, ifreq)[20:24])
                return str(ipaddress.IPv4Network(f'{local_ip}/{mask}', strict=False).broadcast_address)
    except (ImportError, OSError, ValueError, AttributeError):
        return None
    return None

def wake_targets(local_ip, host=HOST, broadcast=None):
    """Build deduplicated WoL (address, port) targets: broadcast + subnet + unicast."""
    addresses = ['255.255.255.255']
    if broadcast is None:
        broadcast = subnet_broadcast(local_ip)
    if broadcast:
        addresses.append(broadcast)
    if host:
        addresses.append(host)
    targets = []
    seen = set()
    for addr in addresses:
        for port in WAKE_PORTS:
            pair = (addr, port)
            if pair not in seen:
                seen.add(pair)
                targets.append(pair)
    return targets

def _wait_for_tv(wait_seconds):
    deadline = time.monotonic() + wait_seconds
    while True:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            return False
        time.sleep(min(WAKE_POLL_INTERVAL, remaining))
        if is_tv_online(timeout=WAKE_PROBE_TIMEOUT):
            return True

def wake():
    started = time.perf_counter()
    try:
        if is_tv_online(timeout=WAKE_PROBE_TIMEOUT):
            try:
                prepare_wake()
            except Exception:
                pass
            timeline.emit('Server → TV', 'TV già online e raggiungibile; nessun pacchetto WoL necessario')
            return record('power:on', started, 'already_online', verified=True,
                already_online=True,
                note='La TV è già accesa e raggiungibile in rete.')

        packet = magic_packet(wake_mac())
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as route:
            route.connect((HOST, 9))
            local_ip = route.getsockname()[0]
        targets = wake_targets(local_ip, HOST)
        packets_sent = 0
        waves_sent = 0
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
            sock.bind((local_ip, 0))
            for wave_wait in WAKE_WAVE_WAITS:
                wave_sent = 0
                last_error = None
                for target in targets:
                    try:
                        sock.sendto(packet, target)
                        wave_sent += 1
                    except OSError as exc:
                        last_error = exc
                if wave_sent == 0:
                    raise last_error or OSError('Nessun pacchetto WoL inviato')
                packets_sent += wave_sent
                waves_sent += 1
                if _wait_for_tv(wave_wait):
                    elapsed_s = time.perf_counter() - started
                    wave_label = 'onda' if waves_sent == 1 else 'onde'
                    timeline.emit('Server → TV',
                        f'Wake-on-LAN: TV accesa e confermata in {elapsed_s:.1f} s ({packets_sent} pacchetti, {waves_sent} {wave_label})')
                    return record('power:on', started, 'online', verified=True,
                        waves=waves_sent, packets=packets_sent, targets=len(targets),
                        note=f'TV accesa e confermata in {elapsed_s:.1f} s.')

        elapsed_s = time.perf_counter() - started
        wave_label = 'onda' if waves_sent == 1 else 'onde'
        timeline.emit('Server → TV',
            f'Wake-on-LAN: {packets_sent} pacchetti inviati ({waves_sent} {wave_label} su {len(targets)} destinazioni); nessuna risposta dalla TV entro {elapsed_s:.1f} s',
            'warning')
        return record('power:on', started, 'sent', verified=False,
            waves=waves_sent, packets=packets_sent, targets=len(targets),
            note='Pacchetti di risveglio inviati (3 onde multi-porta); TV non ancora raggiungibile. Attendi qualche secondo o usa il telecomando IR.')
    except Exception as exc:
        record('power:on', started, 'error', error_type=type(exc).__name__)
        raise RuntimeError(type(exc).__name__) from None

def power_off(remote):
    # Cache the wake address while the TV is still reachable.
    try:
        prepare_wake()
    except Exception:
        pass
    with remote.lock:
        if not remote.tv.is_alive():
            remote.connect()
        started = time.perf_counter()
        try:
            time.sleep(1)
            timeline.emit('Server → TV', 'WS Press KEY_POWER · 200 ms')
            remote.tv.send_key('KEY_POWER', cmd='Press', key_press_delay=0.2)
            timeline.emit('Server → TV', 'WS Release KEY_POWER')
            remote.tv.send_key('KEY_POWER', cmd='Release', key_press_delay=0.2)
            return record('power:off', started, 'sent', key='KEY_POWER',
                method='short_press_release',
                note='Spegnimento richiesto; standby da verificare sullo schermo')
        except Exception as exc:
            record('power:off', started, 'error', error_type=type(exc).__name__)
            raise RuntimeError(type(exc).__name__) from None
        finally:
            remote.close()
