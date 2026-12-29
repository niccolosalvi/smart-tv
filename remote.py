"""Local TV transport. Secrets live outside the checkout; logs contain no payloads."""
import json
import logging
import os
import threading
import time
import urllib.request
import websocket
import ipaddress
import re
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlencode, urlsplit

from samsungtvws import SamsungTVWS
from diagnostics import timeline, tv_event
from native_video import TVVolume
from text_input import (
    extract_youtube_video_id,
    validate_youtube_seek,
    youtube_search_payload,
    youtube_video_payload,
)

logging.getLogger('samsungtvws').setLevel(logging.CRITICAL)
logging.getLogger('websocket').setLevel(logging.CRITICAL)
ROOT = Path(__file__).resolve().parent
STATE = Path(os.environ.get('LOCALAPPDATA', Path.home() / '.local/share')) / 'SmartTVLocale'
STATE.mkdir(parents=True, exist_ok=True)
if os.name != 'nt':
    STATE.chmod(0o700)
# No household address is shipped. Set TV_HOST to the television's LAN IP.
HOST = os.environ.get('TV_HOST', '127.0.0.1')
PORT = int(os.environ.get('TV_PORT', '8002'))
# IDs read from this UE49KS7000 via ed.installedApp.get.
APPS = {
    'youtube': {'name': 'YouTube', 'id': '111299001912'},
    'netflix': {'name': 'Netflix', 'id': '11101200001'},
    'primevideo': {'name': 'Prime Video', 'id': '3201512006785'},
}
ALLOWED = {f'KEY_{d}' for d in range(10)} | {
    'KEY_VOLUP', 'KEY_VOLDOWN', 'KEY_MUTE', 'KEY_CHUP', 'KEY_CHDOWN',
    'KEY_UP', 'KEY_DOWN', 'KEY_LEFT', 'KEY_RIGHT', 'KEY_ENTER', 'KEY_RETURN',
    'KEY_EXIT', 'KEY_HOME', 'KEY_MENU', 'KEY_SOURCE', 'KEY_GUIDE', 'KEY_INFO',
    'KEY_CH_LIST', 'KEY_PLAY', 'KEY_PAUSE', 'KEY_STOP', 'KEY_REWIND', 'KEY_FF', 'KEY_TV',
    'KEY_DTV', 'KEY_HDMI', 'KEY_HDMI1'}

def record(action, started, status, **extra):
    item = dict(timestamp=datetime.now(timezone.utc).isoformat(), action=action,
                elapsed_ms=round((time.perf_counter()-started)*1000, 2), status=status, **extra)
    (ROOT / 'reports').mkdir(exist_ok=True)
    with (ROOT / 'reports/commands.jsonl').open('a', encoding='utf-8') as output:
        output.write(json.dumps(item) + '\n')
    timeline.emit('Server', f'{action} → {status} · {item["elapsed_ms"]} ms' +
                  (' · ' + extra['error_type'] if 'error_type' in extra else ''),
                  'error' if status == 'error' else 'info')
    return item

class ObservedTV(SamsungTVWS):
    def _websocket_event(self, event, response):
        super()._websocket_event(event, response)
        tv_event(event, response)

class Remote:
    def __init__(self, timeout=12, trace_events=False):
        self.lock = threading.Lock()
        self.trace_events = trace_events
        self._closing = set()
        self._status_cache = None
        self._status_time = 0.0
        self._yt_confirmed_psid = None
        self._lounge_token = None
        self._lounge_token_sid = None
        self._lounge_token_time = 0.0
        self._last_youtube_video_id = None
        self._last_youtube_progress = None
        self._lounge_vid_check_time = 0.0
        self.tv = (ObservedTV if trace_events else SamsungTVWS)(host=HOST, port=PORT, timeout=timeout,
            name=os.environ.get('TV_CLIENT_NAME', 'Smart TV Locale'),
            token_file=str(STATE / 'tv-token'), key_press_delay=0.35)

    def invalidate_status_cache(self):
        self._status_cache = None
        self._status_time = 0.0

    def live_status(self, cache_ttl=2.5):
        now = time.monotonic()
        cached = self._status_cache
        if cached is not None and now - self._status_time < cache_ttl:
            return cached.copy()
        timeout = 0.25 if HOST in {'127.0.0.1', 'localhost'} else 1.2
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        try:
            with opener.open(f'http://{HOST}:8001/api/v2/', timeout=timeout) as response:
                if response.status != 200:
                    raise OSError('HTTP ' + str(response.status))
                json.load(response)
        except Exception:
            result = {
                'tv_online': False,
                'power_state': 'standby',
                'active_app': None,
                'running_apps': [],
                'youtube_video_id': None,
                'youtube_progress': None,
            }
            self._status_cache = result
            self._status_time = now
            return result.copy()

        active_app = None
        running_apps = []
        for key, info in APPS.items():
            try:
                with opener.open(f'http://{HOST}:8001/api/v2/applications/{info["id"]}', timeout=0.9) as response:
                    data = json.load(response)
                if data.get('running') is True:
                    running_apps.append(key)
                if data.get('visible') is True and active_app is None:
                    active_app = key
            except Exception:
                continue
        if active_app == 'youtube' and (self._last_youtube_progress is None or now - self._lounge_vid_check_time >= 8.0):
            self._lounge_vid_check_time = now
            dial = self._read_youtube_dial(opener)
            if dial.get('sid'):
                st = self._youtube_lounge_state(opener, dial['sid'], include_progress=True)
                if st:
                    vid = st.get('video_id') or st.get('first_video_id')
                    if vid:
                        self._last_youtube_video_id = vid
                    self._last_youtube_progress = {
                        'video_id': self._last_youtube_video_id,
                        'current_time': st.get('current_time'),
                        'duration': st.get('duration'),
                        'state': st.get('state'),
                        'sampled_at': now,
                    }
        yt_progress = None
        if active_app == 'youtube' and isinstance(self._last_youtube_progress, dict):
            prog = self._last_youtube_progress
            cur = prog.get('current_time')
            dur = prog.get('duration')
            st_code = prog.get('state')
            sampled = prog.get('sampled_at', now)
            if isinstance(cur, (int, float)) and st_code == 1:
                cur = int(round(cur + max(0.0, now - sampled)))
                if isinstance(dur, (int, float)) and dur > 0:
                    cur = min(int(dur), cur)
            yt_progress = {
                'video_id': prog.get('video_id'),
                'current_time': cur,
                'duration': dur,
                'state': st_code,
            }
        result = {
            'tv_online': True,
            'power_state': 'on',
            'active_app': active_app,
            'running_apps': running_apps,
            'youtube_video_id': self._last_youtube_video_id if active_app == 'youtube' else None,
            'youtube_progress': yt_progress,
        }
        self._status_cache = result
        self._status_time = now
        return result.copy()

    def connect(self):
        start = time.perf_counter()
        try:
            if self.tv.connection is not None and not self.tv.is_alive():
                self.close()
            timeline.emit('Server', f'Apertura WebSocket porta {self.tv.port}')
            self.tv.open()
            if getattr(self, 'trace_events', False):
                connection = self.tv.connection
                threading.Thread(target=self._read_events, args=(connection,), daemon=True).start()
            token = STATE / 'tv-token'
            if token.exists() and os.name != 'nt':
                token.chmod(0o600)
            return record('connect', start, 'authorized', port=self.tv.port)
        except Exception as exc:
            # Exception text may contain a response or token. Store only its type.
            record('connect', start, 'error', error_type=type(exc).__name__, port=self.tv.port)
            raise RuntimeError(type(exc).__name__) from None

    def _read_events(self, connection):
        label = hex(id(connection))[-6:]
        try:
            while connection.connected:
                try:
                    raw = connection.recv()
                    if not raw:
                        break
                    response = json.loads(raw)
                    if isinstance(response, dict):
                        self.tv._websocket_event(response.get('event'), response)
                except websocket.WebSocketTimeoutException:
                    continue
                except Exception as exc:
                    if id(connection) not in self._closing:
                        timeline.emit('TV', f'Socket {label}: ricezione terminata · {type(exc).__name__}', 'warning')
                    break
        finally:
            expected = id(connection) in self._closing
            timeline.emit('TV', f'Socket {label}: ' + ('chiusura richiesta dal server' if expected else
                          'collegamento chiuso; il prossimo invio aprirà una nuova connessione'),
                          'info' if expected else 'warning')
            self._closing.discard(id(connection))
            if self.tv.connection is connection:
                connection.connected = False

    def send(self, keys, action=None, pauses=None):
        if not keys or any(key not in ALLOWED for key in keys):
            raise ValueError('Comando non consentito')
        with self.lock:
            if not self.tv.is_alive():
                self.connect()
            else:
                timeline.emit('Server', 'Riutilizzo WebSocket esistente')
            start = time.perf_counter()
            try:
                for index, key in enumerate(keys):
                    timeline.emit('Server → TV', f'WS Click {key}')
                    self.tv.send_key(key, key_press_delay=pauses[index] if pauses else None)
                if any(k in {'KEY_PLAY', 'KEY_PAUSE', 'KEY_FF', 'KEY_REWIND', 'KEY_ENTER', 'KEY_RETURN'} for k in keys):
                    self._lounge_vid_check_time = 0.0
                timeline.emit('Server', 'Scrittura WebSocket completata; nessun ACK di esecuzione previsto per i tasti')
                return record(action or ','.join(keys), start, 'sent',
                    note='Invio WebSocket e pausa inclusa; effetto sullo schermo non confermato')
            except Exception as exc:
                self.tv.close()
                record(action or ','.join(keys), start, 'error', error_type=type(exc).__name__)
                raise RuntimeError(type(exc).__name__) from None

    def set_volume(self, level):
        level = volume_level(level)
        with self.lock:
            start = time.perf_counter()
            tv = TVVolume(HOST)
            try:
                timeline.emit('Server → TV', f'UPnP SetVolume {level}')
                tv.set(level)
            except Exception as exc:
                record('volume_level:' + str(level), start, 'error', error_type=type(exc).__name__)
                raise RuntimeError(type(exc).__name__) from None
            # The command was accepted: a failed read-back must not report it as failed.
            try:
                verified = tv.get() == level
            except Exception:
                verified = False
            return record('volume_level:' + str(level), start, 'sent', transport='upnp', verified=verified,
                          note='Volume confermato dalla TV' if verified else
                          'Volume inviato; livello non confermato dalla TV')

    def search_youtube(self, query):
        body = youtube_search_payload(query)
        with self.lock:
            started = time.perf_counter()
            try:
                # Verified on the KS7000 with YouTube already foregrounded.
                # WebSocket deep links only opened the app and lost the query.
                # The DIAL Origin header is required on Samsung receivers.
                opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
                request = urllib.request.Request(f'http://{HOST}:8080/ws/apps/YouTube',
                    data=body, method='POST', headers={
                        'Origin': 'https://www.youtube.com',
                        'Content-Type': 'application/x-www-form-urlencoded'})
                timeline.emit('Server → TV', 'DIAL ricerca YouTube · query esclusa dai log')
                with opener.open(request, timeout=6) as response:
                    http_status = response.status
                return record('youtube:search', started, 'sent', transport='dial',
                              http_status=http_status,
                              note='Ricerca richiesta nell’app YouTube; risultati non letti dal server')
            except Exception as exc:
                record('youtube:search', started, 'error', error_type=type(exc).__name__)
                raise RuntimeError(type(exc).__name__) from None

    def _read_youtube_dial(self, opener):
        try:
            with opener.open(f'http://{HOST}:8080/ws/apps/YouTube', timeout=2) as response:
                raw = response.read()
            xml = raw.decode('utf-8', 'replace') if isinstance(raw, (bytes, bytearray)) else str(raw)
        except Exception:
            return {'state': None, 'oisi': None, 'ts': None, 'psid': None, 'sid': None}
        def tag(name):
            match = re.search(rf'<{name}>([^<]*)</{name}>', xml)
            return match.group(1) if match else None
        return {
            'state': tag('state'),
            'oisi': tag('oisi'),
            'ts': tag('oisiTimestamp'),
            'psid': tag('passiveSessionId'),
            'sid': tag('screenId'),
        }

    def _get_lounge_token(self, opener, screen_id, force_refresh=False):
        if not screen_id or HOST in {'127.0.0.1', 'localhost'}:
            return None
        now = time.monotonic()
        if (not force_refresh and self._lounge_token
                and self._lounge_token_sid == screen_id
                and now - self._lounge_token_time < 3600):
            return self._lounge_token
        data = urlencode({'screen_ids': screen_id}).encode('utf-8')
        token_req = urllib.request.Request(
            'https://www.youtube.com/api/lounge/pairing/get_lounge_token_batch',
            data=data, method='POST')
        with opener.open(token_req, timeout=2.5) as response:
            token_data = json.load(response)
        screens = token_data.get('screens') or []
        if not screens or not screens[0].get('loungeToken'):
            return None
        self._lounge_token = screens[0]['loungeToken']
        self._lounge_token_sid = screen_id
        self._lounge_token_time = now
        return self._lounge_token

    def _youtube_lounge_state(self, opener, screen_id, include_progress=False):
        try:
            lounge_token = self._get_lounge_token(opener, screen_id)
            if not lounge_token:
                return None
            base_params = {
                'device': 'REMOTE_CONTROL',
                'id': '12345678-9abc-4def-8123-456789abcdef',
                'name': 'SmartTVLocale',
                'app': 'youtube-desktop',
                'mdx-version': '3',
                'VER': '8',
                'v': '2',
                'CVER': '1',
            }
            params = urlencode({
                **base_params,
                'RID': '1',
                'zx': str(int(time.time() * 1000)),
                't': '1',
            })
            bind_req = urllib.request.Request(
                f'https://www.youtube.com/api/lounge/bc/bind?{params}',
                data=urlencode({'count': '0'}).encode('utf-8'),
                headers={
                    'X-YouTube-LoungeId-Token': lounge_token,
                    'Content-Type': 'application/x-www-form-urlencoded',
                },
                method='POST')
            with opener.open(bind_req, timeout=2.5) as response:
                raw = response.read()
            bind_text = raw.decode('utf-8', 'replace') if isinstance(raw, (bytes, bytearray)) else str(raw)
            if '"loungeStatus"' not in bind_text:
                return None
            vid = re.search(r'"videoId"\s*:\s*"([^"]+)"', bind_text)
            fvid = re.search(r'"firstVideoId"\s*:\s*"([^"]+)"', bind_text)
            c_sid = re.search(r'\["c","([^"]+)"', bind_text)
            g_ses = re.search(r'\["S","([^"]+)"', bind_text)
            info = {
                'video_id': vid.group(1) if vid else None,
                'first_video_id': fvid.group(1) if fvid else None,
                'sid': c_sid.group(1) if c_sid else None,
                'gsessionid': g_ses.group(1) if g_ses else None,
                'lounge_token': lounge_token,
                'current_time': None,
                'duration': None,
                'state': None,
            }
            if include_progress and info['sid'] and info['gsessionid']:
                get_params = urlencode({
                    **base_params,
                    'SID': info['sid'],
                    'gsessionid': info['gsessionid'],
                    'RID': 'rpc',
                    'CI': '0',
                    'AID': '0',
                    'TYPE': 'xmlhttp',
                    'zx': str(int(time.time() * 1000)),
                    't': '1',
                })
                get_req = urllib.request.Request(
                    f'https://www.youtube.com/api/lounge/bc/bind?{get_params}',
                    headers={'X-YouTube-LoungeId-Token': lounge_token},
                    method='GET')
                lines = []
                with opener.open(get_req, timeout=2.0) as rpc_resp:
                    for _ in range(25):
                        line = rpc_resp.fp.readline()
                        if not line:
                            break
                        s = line.decode('utf-8', 'replace')
                        lines.append(s)
                        if 'nowPlaying' in s or 'onStateChange' in s or s.strip() == ']':
                            break
                rpc_text = ''.join(lines)
                np_match = re.search(r'\["(?:nowPlaying|onStateChange)"\s*,\s*(\{[^\]]+\})\]', rpc_text)
                if np_match:
                    np = json.loads(np_match.group(1))
                    if np.get('videoId'):
                        info['video_id'] = np['videoId']
                    if np.get('currentTime') is not None:
                        info['current_time'] = max(0, int(round(float(np['currentTime']))))
                    if np.get('duration') is not None:
                        info['duration'] = max(0, int(round(float(np['duration']))))
                    if np.get('state') is not None:
                        info['state'] = int(np['state'])
            return info
        except Exception:
            return None

    def _youtube_lounge_play(self, opener, screen_id, video_id):
        try:
            st = self._youtube_lounge_state(opener, screen_id)
            if not st or not st.get('sid') or not st.get('gsessionid'):
                return None
            params = urlencode({
                'device': 'REMOTE_CONTROL',
                'id': '12345678-9abc-4def-8123-456789abcdef',
                'name': 'SmartTVLocale',
                'app': 'youtube-desktop',
                'mdx-version': '3',
                'VER': '8',
                'v': '2',
                'CVER': '1',
                'SID': st['sid'],
                'gsessionid': st['gsessionid'],
                'RID': '2',
                'AID': '1',
                'zx': str(int(time.time() * 1000)),
                't': '1',
            })
            cmd_body = urlencode({
                'count': '1',
                'ofs': '0',
                'req0__sc': 'setPlaylist',
                'req0_videoId': video_id,
                'req0_currentTime': '0',
                'req0_currentIndex': '-1',
            }).encode('utf-8')
            req = urllib.request.Request(
                f'https://www.youtube.com/api/lounge/bc/bind?{params}',
                data=cmd_body,
                headers={
                    'X-YouTube-LoungeId-Token': st['lounge_token'],
                    'Content-Type': 'application/x-www-form-urlencoded',
                },
                method='POST')
            timeline.emit('Server → TV', 'Lounge setPlaylist avvio diretto video YouTube · link escluso dai log')
            with opener.open(req, timeout=2.5) as response:
                return response.status
        except Exception:
            return None

    def _youtube_lounge_seek(self, opener, screen_id, seconds):
        try:
            st = self._youtube_lounge_state(opener, screen_id)
            if not st or not st.get('sid') or not st.get('gsessionid'):
                return None
            params = urlencode({
                'device': 'REMOTE_CONTROL',
                'id': '12345678-9abc-4def-8123-456789abcdef',
                'name': 'SmartTVLocale',
                'app': 'youtube-desktop',
                'mdx-version': '3',
                'VER': '8',
                'v': '2',
                'CVER': '1',
                'SID': st['sid'],
                'gsessionid': st['gsessionid'],
                'RID': '2',
                'AID': '1',
                'zx': str(int(time.time() * 1000)),
                't': '1',
            })
            cmd_body = urlencode({
                'count': '1',
                'ofs': '0',
                'req0__sc': 'seekTo',
                'req0_newTime': str(int(seconds)),
            }).encode('utf-8')
            req = urllib.request.Request(
                f'https://www.youtube.com/api/lounge/bc/bind?{params}',
                data=cmd_body,
                headers={
                    'X-YouTube-LoungeId-Token': st['lounge_token'],
                    'Content-Type': 'application/x-www-form-urlencoded',
                },
                method='POST')
            timeline.emit('Server → TV', f'Lounge seekTo YouTube: {int(seconds)} s')
            with opener.open(req, timeout=2.5) as response:
                vid = st.get('video_id') or st.get('first_video_id')
                if vid:
                    self._last_youtube_video_id = vid
                return response.status
        except Exception:
            return None

    def seek_youtube(self, seconds):
        sec = validate_youtube_seek(seconds)
        with self.lock:
            started = time.perf_counter()
            try:
                opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
                dial = self._read_youtube_dial(opener)
                if dial.get('state') != 'running' or not dial.get('sid'):
                    raise RuntimeError('YouTubeNotRunning')
                http_status = self._youtube_lounge_seek(opener, dial['sid'], sec)
                if http_status is None:
                    raise RuntimeError('YouTubeLoungeUnavailable')
                if isinstance(self._last_youtube_progress, dict):
                    self._last_youtube_progress = {
                        **self._last_youtube_progress,
                        'current_time': sec,
                        'sampled_at': time.monotonic(),
                    }
                self._lounge_vid_check_time = 0.0
                self.invalidate_status_cache()
                return record('youtube:seek', started, 'sent', transport='lounge',
                              http_status=http_status, seconds=sec,
                              note=f'Salto a {sec // 60}:{sec % 60:02d} inviato a YouTube sulla TV')
            except Exception as exc:
                record('youtube:seek', started, 'error', error_type=type(exc).__name__)
                raise RuntimeError(type(exc).__name__) from None

    def _send_enter_reliable(self):
        for attempt in range(2):
            try:
                if not self.tv.is_alive():
                    self.connect()
                else:
                    timeline.emit('Server', 'Riutilizzo WebSocket esistente')
                timeline.emit('Server → TV', 'WS Click KEY_ENTER · selezione profilo YouTube')
                self.tv.send_key('KEY_ENTER')
                return
            except Exception:
                self.close()
                if attempt == 1:
                    raise

    def play_youtube_url(self, url, launch_delay=None):
        video_id = extract_youtube_video_id(url)
        body = youtube_video_payload(url)
        with self.lock:
            started = time.perf_counter()
            try:
                opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
                app_url = f'http://{HOST}:8001/api/v2/applications/{APPS["youtube"]["id"]}'
                dial_url = f'http://{HOST}:8080/ws/apps/YouTube'

                def wait(seconds):
                    if launch_delay is not None:
                        if launch_delay > 0:
                            time.sleep(launch_delay)
                    elif seconds > 0:
                        time.sleep(seconds)

                def send_dial():
                    dial_req = urllib.request.Request(dial_url,
                        data=body, method='POST', headers={
                            'Origin': 'https://www.youtube.com',
                            'Content-Type': 'application/x-www-form-urlencoded'})
                    timeline.emit('Server → TV', 'DIAL avvio video YouTube · link escluso dai log')
                    with opener.open(dial_req, timeout=6) as response:
                        return response.status

                pre_dial = self._read_youtube_dial(opener)
                was_ui_ready = (
                    pre_dial['state'] == 'running'
                    and bool(pre_dial['sid'])
                    and bool(pre_dial['psid'])
                )

                cur_dial = pre_dial
                visible = True
                ok_sent = 0
                transport = 'lounge'

                # Fast path: YouTube is ALREADY open. Do NOT relaunch via REST or DIAL!
                if was_ui_ready:
                    lounge_status = self._youtube_lounge_play(opener, cur_dial['sid'], video_id)
                    if lounge_status is not None:
                        http_status = lounge_status
                        wait(1.2)
                        st = self._youtube_lounge_state(opener, cur_dial['sid'])
                        if st is not None and st['video_id'] is None:
                            ok_sent += 1
                            transport = 'lounge+ws'
                            timeline.emit('Server', 'Schermata profilo ancora aperta: invio OK automatico')
                            self._send_enter_reliable()
                            self._yt_confirmed_psid = cur_dial.get('psid')
                            wait(1.8)
                            st2 = self._youtube_lounge_state(opener, cur_dial['sid'])
                            if st2 is not None and st2['video_id'] != video_id:
                                self._youtube_lounge_play(opener, cur_dial['sid'], video_id)
                        else:
                            self._yt_confirmed_psid = cur_dial.get('psid')
                        self._last_youtube_video_id = video_id
                        self._lounge_vid_check_time = time.monotonic()
                        self.invalidate_status_cache()
                        return record('youtube:play', started, 'sent', transport=transport,
                                      http_status=http_status, visible=True,
                                      profile_confirmed=ok_sent > 0,
                                      note='Video avviato direttamente su YouTube già aperto' if ok_sent == 0 else
                                           'Profilo confermato con OK e video avviato su YouTube')

                # Cold / splash path (or offline DIAL fallback when YouTube wasn't ready)
                was_visible = False
                try:
                    with opener.open(app_url, timeout=2) as response:
                        pre_rest = json.load(response)
                        was_visible = pre_rest.get('visible') is True
                except Exception:
                    pass

                visible = was_visible
                if not was_ui_ready:
                    if launch_delay is None and self.tv.connection is not None:
                        self.close()
                    if not was_visible:
                        launch_req = urllib.request.Request(app_url, data=b'', method='POST')
                        timeline.emit('Server → TV', 'REST POST apertura YouTube per riproduzione link')
                        with opener.open(launch_req, timeout=6) as response:
                            launch_status = response.status
                        timeline.emit('TV', f'REST apertura YouTube: HTTP {launch_status}')
                        visible = True
                    max_polls = 1 if launch_delay is not None else 48
                    for _ in range(max_polls):
                        wait(0.5)
                        d = self._read_youtube_dial(opener)
                        cur_dial = d
                        if d['state'] == 'running' and d['sid'] and d['psid']:
                            if not pre_dial['sid'] or d['psid'] != pre_dial['psid']:
                                timeline.emit('TV', 'Schermata selezione profilo YouTube caricata')
                                wait(2.2)
                                break

                if not was_ui_ready or cur_dial.get('psid') != self._yt_confirmed_psid:
                    ok_sent += 1
                    timeline.emit('Server', 'Selezione profilo YouTube: invio OK automatico')
                    self._send_enter_reliable()
                    self._yt_confirmed_psid = cur_dial.get('psid')
                    wait(2.0)

                lounge_status = self._youtube_lounge_play(opener, cur_dial.get('sid'), video_id)
                if lounge_status is not None:
                    http_status = lounge_status
                    transport = 'rest+ws+lounge'
                else:
                    http_status = send_dial()
                    transport = 'rest+ws+dial'

                self._last_youtube_video_id = video_id
                self._lounge_vid_check_time = time.monotonic()
                self.invalidate_status_cache()
                return record('youtube:play', started, 'sent', transport=transport,
                              http_status=http_status, visible=visible,
                              profile_confirmed=ok_sent > 0,
                              note='YouTube aperto, profilo confermato con OK e video avviato' if ok_sent > 0 else
                                   'YouTube già nel profilo attivo e video avviato')
            except Exception as exc:
                self.tv.close()
                record('youtube:play', started, 'error', error_type=type(exc).__name__)
                raise RuntimeError(type(exc).__name__) from None

    def switch_to_tv(self):
        # Some Tizen apps ignore tuner keys while foregrounded, and this
        # UE49KS7000 ignores KEY_TV/KEY_DTV from HDMI; KEY_CHUP reliably
        # switches the TV back to the antenna tuner from HDMI.
        return self.send(['KEY_EXIT', 'KEY_CHUP'], 'source:tv',
                         pauses=[2.0, 0.35])

    def switch_to_pc(self):
        # Samsung 2016 Tizen (KS7000) ignores discrete KEY_HDMI1 over WebSocket;
        # KEY_HDMI switches/cycles active HDMI inputs without a trailing KEY_EXIT.
        return self.send(['KEY_EXIT', 'KEY_HDMI'], 'source:pc:hdmi',
                         pauses=[2.0, 0.35])

    def open_screen(self, url, reuse=False):
        # Only the local receiver is allowed, never an arbitrary browsing URL.
        try:
            target = urlsplit(url)
            address = ipaddress.IPv4Address(target.hostname)
            if (target.scheme != 'http' or not target.port or
                    target.path != '/screen' or target.query or target.fragment or
                    target.username or target.password or address.is_loopback or
                    address.is_unspecified or address.is_multicast):
                raise ValueError()
        except (ValueError, TypeError, AttributeError):
            raise ValueError('Indirizzo del ricevitore non valido') from None
        with self.lock:
            if not self.tv.is_alive():
                self.connect()
            started = time.perf_counter()
            try:
                timeline.emit('Server → TV', 'WS apertura browser sulla pagina schermo PC')
                # Native launch passes the URL to the browser, including when
                # another application is foregrounded. No keyboard focus needed.
                if reuse:
                    # Foreground the existing browser without opening another URL tab.
                    self.tv.run_app('org.tizen.browser', 'NATIVE_LAUNCH', '')
                else:
                    self.tv.open_browser(url)
                return record('screen:open', started, 'sent', transport='websocket',
                              note='Apertura browser richiesta; caricamento pagina non confermato')
            except Exception as exc:
                self.tv.close()
                record('screen:open', started, 'error', error_type=type(exc).__name__)
                raise RuntimeError(type(exc).__name__) from None

    def open_native_receiver(self, url):
        import re
        target=urlsplit(url)
        try:
            address=ipaddress.IPv4Address(target.hostname)
            if (target.scheme!='http' or not target.port or target.username or target.password or
                target.query or target.fragment or address.is_loopback or address.is_unspecified or
                address.is_multicast or not re.fullmatch(r'/native/[A-Za-z0-9_-]{32}/stream\.ts',target.path)):
                raise ValueError()
        except (ValueError,TypeError):raise ValueError('Indirizzo video nativo non valido') from None
        with self.lock:
            if not self.tv.is_alive():self.connect()
            self.tv.run_app('SmartTVRx1.Receiver','DEEP_LINK',json.dumps({'url':url}))

    def launch_app(self, app):
        if not isinstance(app, str) or app not in APPS:
            raise ValueError('App non consentita')
        with self.lock:
            started = time.perf_counter()
            try:
                # REST launch was verified on this model. WS deep-link launch
                # opened YouTube but did not bring Netflix to the foreground.
                opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
                url = f'http://{HOST}:8001/api/v2/applications/{APPS[app]["id"]}'
                request = urllib.request.Request(url, data=b'', method='POST')
                timeline.emit('Server → TV', f'REST POST apertura {APPS[app]["name"]}')
                with opener.open(request, timeout=6) as response:
                    http_status = response.status
                timeline.emit('TV', f'REST apertura {APPS[app]["name"]}: HTTP {http_status}')
                state = {}
                for _ in range(2):
                    time.sleep(1)
                    try:
                        with opener.open(url, timeout=3) as response:
                            data = json.load(response)
                        state = {k: data.get(k) if isinstance(data.get(k), bool) else None
                                 for k in ('running', 'visible')}
                        timeline.emit('TV', f'Stato {APPS[app]["name"]}: running={state["running"]}, visible={state["visible"]} (dichiarato dalla TV)')
                    except Exception as exc:
                        state = {'state_error_type': type(exc).__name__}
                        break
                    if state.get('visible') is True:
                        break
                return record('app:' + app, started, 'sent', transport='rest',
                    http_status=http_status, app_name=APPS[app]['name'], **state,
                    note='Stato dichiarato dalla TV; riproduzione e accesso account non verificati')
            except Exception as exc:
                record('app:' + app, started, 'error', error_type=type(exc).__name__)
                raise RuntimeError(type(exc).__name__) from None

    def close_screen(self):
        # The native browser isn't exposed by the 2016 TV REST applications API
        # (returns 404). Samsung defines a long Return press as forced app exit.
        with self.lock:
            if not self.tv.is_alive():
                self.connect()
            started = time.perf_counter()
            pressed = False
            try:
                timeline.emit('Server → TV', 'WS Return lungo: termina browser')
                self.tv.send_key('KEY_RETURN', cmd='Press', key_press_delay=0)
                pressed = True
                time.sleep(2)
                self.tv.send_key('KEY_RETURN', cmd='Release', key_press_delay=0)
                pressed = False
                return record('screen:stop', started, 'sent', transport='websocket',
                              note='Uscita forzata dal browser richiesta; elenco schede non esposto dalla TV')
            except Exception as exc:
                if pressed:
                    try:
                        self.tv.send_key('KEY_RETURN', cmd='Release', key_press_delay=0)
                    except Exception:
                        pass
                self.tv.close()
                record('screen:stop', started, 'error', error_type=type(exc).__name__)
                raise RuntimeError(type(exc).__name__) from None

    def close(self):
        if getattr(self, 'trace_events', False) and self.tv.connection is not None:
            self._closing.add(id(self.tv.connection))
        self.tv.close()

def channel_keys(channel):
    value = str(channel)
    if not value.isascii() or not value.isdigit() or not 1 <= len(value) <= 4 or int(value) == 0:
        raise ValueError('Inserisci un canale da 1 a 9999')
    return [f'KEY_{digit}' for digit in value] + ['KEY_ENTER']


MAX_VOLUME_LEVEL = 50  # Guards against misheard voice commands.


def volume_level(level):
    if type(level) is not int or not 0 <= level <= MAX_VOLUME_LEVEL:
        raise ValueError(f'Volume da 0 a {MAX_VOLUME_LEVEL}')
    return level


def volume_keys(step):
    if type(step) is not int or step not in {-2, 2}:
        raise ValueError('Volume: solo passi di due')
    return ['KEY_VOLUP' if step > 0 else 'KEY_VOLDOWN'] * 2
