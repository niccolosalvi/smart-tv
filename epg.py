"""Small, cached XMLTV guide. No TV commands, API keys or browser-side trackers."""
import gzip
import io
import json
import threading
import time
import urllib.request
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta, tzinfo
from email.utils import parsedate_to_datetime
from pathlib import Path


def _last_sunday(year, month):
    if month == 12:
        last = datetime(year, 12, 31)
    else:
        last = datetime(year, month + 1, 1) - timedelta(days=1)
    offset = (last.weekday() - 6) % 7
    return last.day - offset


class _EuropeRomeFallback(tzinfo):
    """Exact EU DST rule for Europe/Rome when OS/venv lacks tzdata."""
    def _is_dst(self, dt):
        if dt is None:
            return False
        utc = (dt.replace(tzinfo=None) - timedelta(hours=1))
        start = datetime(dt.year, 3, _last_sunday(dt.year, 3), 1)
        end = datetime(dt.year, 10, _last_sunday(dt.year, 10), 1)
        return start <= utc < end

    def utcoffset(self, dt):
        return timedelta(hours=2 if self._is_dst(dt) else 1)

    def dst(self, dt):
        return timedelta(hours=1 if self._is_dst(dt) else 0)

    def tzname(self, dt):
        return 'CEST' if self._is_dst(dt) else 'CET'


try:
    from zoneinfo import ZoneInfo
    ROME = ZoneInfo('Europe/Rome')
except Exception:
    ROME = _EuropeRomeFallback()
CACHE_SCHEMA = 2

# italy5 labels yesterday's listings as today (audit 2026-10-24); italy3 also
# has timezone errors. Never silently fall back to either feed or shift dates.
# Open-EPG consolidated italy*.xml.gz into italy.xml.gz (italy8 now returns 404).
# Checked against broadcaster listings for all six favorites (2026-12-18).
SOURCE = 'https://www.open-epg.com/files/italy.xml.gz'
FAVORITES = [('5', 'Canale 5', 'Canale5.it'), ('6', 'Italia 1', 'Italia1.it'),
             ('8', 'TV8', 'Tv8.it'), ('9', 'NOVE', 'Nove.it'), ('20', '20 Mediaset', '20Mediaset.it'),
             ('52', 'DMAX', 'Dmax.it')]
ALL_CHANNELS = [
    ('1', 'Rai 1', 'Rai1.it', 'generalisti'),
    ('2', 'Rai 2', 'Rai2.it', 'generalisti'),
    ('3', 'Rai 3', 'Rai3.it', 'generalisti'),
    ('4', 'Rete 4', 'Rete4.it', 'generalisti'),
    ('5', 'Canale 5', 'Canale5.it', 'generalisti'),
    ('6', 'Italia 1', 'Italia1.it', 'generalisti'),
    ('7', 'La7', 'La7.it', 'generalisti'),
    ('8', 'TV8', 'Tv8.it', 'generalisti'),
    ('9', 'NOVE', 'Nove.it', 'generalisti'),
    ('20', '20 Mediaset', '20Mediaset.it', 'cinema'),
    ('21', 'Rai 4', 'Rai4.it', 'cinema'),
    ('22', 'Iris', 'Iris.it', 'cinema'),
    ('23', 'Rai 5', 'Rai5.it', 'intrattenimento'),
    ('24', 'Rai Movie', 'RaiMovie.it', 'cinema'),
    ('25', 'Rai Premium', 'RaiPremium.it', 'cinema'),
    ('26', 'Cielo', 'Cielo.it', 'intrattenimento'),
    ('27', 'Twentyseven', 'TwentySeven.it', 'cinema'),
    ('28', 'TV2000', 'TV2000.it', 'generalisti'),
    ('29', 'La7d', 'La7D.it', 'intrattenimento'),
    ('30', 'La5', 'La5.it', 'intrattenimento'),
    ('31', 'Real Time', 'RealTime.it', 'intrattenimento'),
    ('33', 'Food Network', 'FoodNetwork.it', 'intrattenimento'),
    ('34', 'Cine34', 'Cine34.it', 'cinema'),
    ('35', 'Focus', 'Focus.it', 'intrattenimento'),
    ('36', 'RTL 102.5', 'RTL1025.it', 'intrattenimento'),
    ('37', 'Warner TV', 'WarnerTV.it', 'cinema'),
    ('38', 'Giallo', 'Giallo.it', 'cinema'),
    ('39', 'Top Crime', 'TopCrime.it', 'cinema'),
    ('40', 'Boing', 'Boing.it', 'ragazzi'),
    ('41', 'K2', 'K2.it', 'ragazzi'),
    ('42', 'Rai Gulp', 'RaiGulp.it', 'ragazzi'),
    ('43', 'Rai Yoyo', 'RaiYoyo.it', 'ragazzi'),
    ('44', 'Frisbee', 'Frisbee.it', 'ragazzi'),
    ('46', 'Cartoonito', 'Cartoonito.it', 'ragazzi'),
    ('47', 'Super!', 'Super.it', 'ragazzi'),
    ('48', 'Rai News 24', 'RaiNews24.it', 'info'),
    ('49', 'Mediaset Italia 2', 'MediasetItaliaDue.it', 'cinema'),
    ('50', 'Sky TG24', 'SkyTG24.it', 'info'),
    ('51', 'TGCOM24', 'TgCom24.it', 'info'),
    ('52', 'DMAX', 'Dmax.it', 'intrattenimento'),
    ('54', 'Rai Storia', 'RaiStoria.it', 'intrattenimento'),
    ('56', 'HGTV', 'Hgtv.it', 'intrattenimento'),
    ('58', 'Rai Sport', 'RaiSport.it', 'info'),
    ('60', 'Sportitalia', 'Sportitalia.it', 'info'),
    ('67', 'R101 TV', 'R101tv.it', 'intrattenimento'),
]
# Provider updates daily and asks clients to download once a day.
INTERVAL = 86400
RETRY_INTERVAL = 21600


def parse_time(value):
    parsed = datetime.strptime(value, '%Y%m%d%H%M%S %z')
    return parsed.timestamp()


def parse_guide(data, channels=FAVORITES, include_desc=False):
    if b'<!DOCTYPE' in data.upper() or b'<!ENTITY' in data.upper():
        raise ValueError('Unsupported XML declarations')
    root = ET.fromstring(data)
    if root.tag != 'tv':
        raise ValueError('Not XMLTV')
    mapping = {entry[2]: entry[0] for entry in channels}
    result = {entry[0]: [] for entry in channels}
    for item in root.iter('programme'):
        number = mapping.get(item.get('channel'))
        if number is None:
            continue
        try:
            start, end = parse_time(item.get('start', '')), parse_time(item.get('stop', ''))
            title = (item.findtext('title') or '').strip()[:300]
            if start < end and title:
                entry = {'start': start, 'end': end, 'title': title}
                if include_desc:
                    desc = ' '.join((item.findtext('desc') or '').split())[:240]
                    if desc:
                        entry['desc'] = desc
                result[number].append(entry)
        except (ValueError, TypeError):
            continue
    for items in result.values():
        items.sort(key=lambda item: item['start'])
    return result


class Feed(dict):
    """Programs with the provider's file timestamp, separate from download time."""
    def __init__(self, programs, modified_at=None):
        super().__init__(programs)
        self.modified_at = modified_at


def download():
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    request = urllib.request.Request(SOURCE, headers={'User-Agent': 'SmartTVLocale/1.0 (personal EPG)'})
    with opener.open(request, timeout=25) as response:
        compressed = response.read(4 * 1024 * 1024 + 1)
        try:
            modified_at = parsedate_to_datetime(response.headers['Last-Modified']).timestamp()
        except (TypeError, ValueError, KeyError, OverflowError):
            modified_at = None
    if len(compressed) > 4 * 1024 * 1024:
        raise ValueError('Guide download too large')
    with gzip.GzipFile(fileobj=io.BytesIO(compressed)) as stream:
        data = stream.read(24 * 1024 * 1024 + 1)
    if len(data) > 24 * 1024 * 1024:
        raise ValueError('Guide too large')
    return Feed(parse_guide(data, channels=ALL_CHANNELS, include_desc=True), modified_at)


class Guide:
    def __init__(self, path, fetch=download, clock=time.time):
        self.path, self.fetch, self.clock = Path(path), fetch, clock
        self.lock = threading.Lock()
        self.stop = threading.Event()
        self.updated = 0
        self.source_updated = None
        self.programs = {}
        self.error = None
        self.worker = None
        try:
            saved = json.loads(self.path.read_text(encoding='utf-8'))
            if saved['source'] != SOURCE:
                raise ValueError('Different source')
            self.updated = float(saved['updated'])
            self.source_updated = saved.get('source_updated')
            self.programs = self.validate(saved['programs'])
            if any(not self.programs[n] for n, _, _ in FAVORITES):
                self.updated = 0  # New favorite: refill cache, keep existing listings.
            elif saved.get('schema') != CACHE_SCHEMA:
                self.updated = 0  # Upgrade older 6-channel cache to full catalogue.
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            self.updated, self.programs, self.source_updated = 0, {}, None
        self.next_attempt = self.updated + INTERVAL if self.updated else self.clock()

    @staticmethod
    def validate(programs):
        result = {}
        for number, _, _, _ in ALL_CHANNELS:
            items = programs.get(number, [])
            cleaned = []
            for p in items:
                title = p.get('title') if isinstance(p, dict) else None
                if not isinstance(title, str) or not title:
                    continue
                start, end = float(p['start']), float(p['end'])
                if not (0 < start < end < 4102444800):
                    continue
                entry = {'start': start, 'end': end, 'title': title[:300]}
                desc = p.get('desc')
                if isinstance(desc, str) and desc.strip():
                    entry['desc'] = desc.strip()[:240]
                cleaned.append(entry)
            result[number] = sorted(cleaned, key=lambda p: p['start'])
        return result

    def update(self):
        try:
            fetched = self.fetch()
            programs = self.validate(fetched)
            source_updated = getattr(fetched, 'modified_at', None)
            now = self.clock()
            # Do not overwrite useful cache with an empty/expired or mis-mapped feed.
            if any(not any(p['end'] > now for p in programs[n]) for n, _, _ in FAVORITES):
                raise ValueError('Incomplete or expired guide')
            saved = {'source': SOURCE, 'schema': CACHE_SCHEMA, 'updated': now,
                     'source_updated': source_updated, 'programs': programs}
            self.path.parent.mkdir(parents=True, exist_ok=True)
            temp = self.path.with_suffix('.tmp')
            temp.write_text(json.dumps(saved, ensure_ascii=False), encoding='utf-8')
            temp.replace(self.path)
            with self.lock:
                self.updated, self.programs, self.error = now, programs, None
                self.source_updated = source_updated
                self.next_attempt = now + INTERVAL
            return True
        except Exception as exc:
            with self.lock:
                self.error = type(exc).__name__
                self.next_attempt = self.clock() + RETRY_INTERVAL
            return False

    def snapshot(self):
        now = self.clock()
        with self.lock:
            channels = []
            for number, name, _ in FAVORITES:
                items = self.programs.get(number, [])
                current = next((p for p in items if p['start'] <= now < p['end']), None)
                upcoming = next((p for p in items if p['start'] > now), None)
                channels.append({'number': number, 'name': name, 'current': current, 'next': upcoming})
            return {'source': 'Open-EPG · Italy', 'source_url': SOURCE,
                    'updated_at': self.updated or None, 'downloaded_at': self.updated or None,
                    'source_updated_at': self.source_updated, 'server_time': now,
                    'auto_refresh': self.worker is not None and self.worker.is_alive(),
                    'next_refresh_at': self.next_attempt,
                    'stale': not self.updated or now - (self.source_updated or self.updated) > INTERVAL * 2,
                    'error': self.error, 'channels': channels}

    def full_snapshot(self, day=None):
        now = self.clock()
        day_start = day_end = None
        if day:
            parsed_day = datetime.strptime(day, '%Y-%m-%d').replace(tzinfo=ROME)
            day_start = parsed_day.timestamp()
            next_day = (parsed_day.replace(hour=12) + timedelta(days=1)).replace(
                hour=0, minute=0, second=0, microsecond=0)
            day_end = next_day.timestamp()
        with self.lock:
            days = set()
            channels = []
            for number, name, _, category in ALL_CHANNELS:
                items = self.programs.get(number, [])
                for p in items:
                    days.add(datetime.fromtimestamp(p['start'], ROME).strftime('%Y-%m-%d'))
                current = next((p for p in items if p['start'] <= now < p['end']), None)
                upcoming = next((p for p in items if p['start'] > now), None)
                if day_start is not None:
                    selected = [p for p in items if p['end'] > day_start and p['start'] < day_end]
                else:
                    selected = list(items)
                channels.append({
                    'number': number,
                    'name': name,
                    'category': category,
                    'current': current,
                    'next': upcoming,
                    'programs': selected,
                })
            return {
                'source': 'Open-EPG · Italy',
                'source_url': SOURCE,
                'updated_at': self.updated or None,
                'downloaded_at': self.updated or None,
                'source_updated_at': self.source_updated,
                'server_time': now,
                'auto_refresh': self.worker is not None and self.worker.is_alive(),
                'next_refresh_at': self.next_attempt,
                'stale': not self.updated or now - (self.source_updated or self.updated) > INTERVAL * 2,
                'error': self.error,
                'days': sorted(days),
                'selected_day': day,
                'channels': channels,
            }

    def start(self):
        if self.worker is not None:
            return
        def run():
            while not self.stop.is_set():
                delay = self.next_attempt - self.clock()
                if delay > 0:
                    self.stop.wait(min(delay, INTERVAL))
                    continue
                self.update()
        self.worker = threading.Thread(target=run, name='epg-refresh', daemon=True)
        self.worker.start()
