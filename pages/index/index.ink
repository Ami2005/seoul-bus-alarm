<script def>
{
  "navigationBarTitleText": "서울 버스 알람",
  "description": "서울 버스 정류소 고유번호(ARS ID 5자리)로 실시간 도착 정보를 보여 주고, routeNo 노선 버스가 alertMinutes 분 이내로 오면 알람을 울립니다. 정류소·노선·알림 시간을 새로 지정하거나 바꿀 때마다 호출합니다.",
  "schema": {
    "data": {
      "type": "object",
      "required": ["arsId"],
      "properties": {
        "arsId": {
          "type": "string",
          "pattern": "^[0-9]{5}$",
          "description": "서울 버스 정류소 고유번호(ARS ID). 정류소 표지판의 5자리 숫자. 예: 02145"
        },
        "routeNo": {
          "type": "string",
          "maxLength": 12,
          "description": "선택. 알림 받을 노선 번호. 예: 472, N13, 마포08"
        },
        "alertMinutes": {
          "type": "integer",
          "minimum": 1,
          "maximum": 60,
          "default": 3,
          "description": "선택. 버스가 몇 분 이내로 오면 알릴지(정수 분)."
        }
      }
    }
  }
}
</script>

<script setup>
// 공공데이터포털(data.go.kr) "서울특별시_정류소정보조회 서비스" 인증키(Encoding 키)를 그대로 붙여 넣으세요.
const SERVICE_KEY = '';
// 서울 버스정보시스템 API는 현재 HTTP로만 응답합니다(HTTPS 연결 불가 확인: 2026-12-05).
const API_URL = 'http://ws.bus.go.kr/api/rest/stationinfo/getStationByUid';
const POLL_INTERVAL_MS = 30000;
const REQUEST_TIMEOUT_MS = 8000;
const DEFAULT_ALERT_MINUTES = 3;
const MAX_ALERT_MINUTES = 60;
const MAX_BOARD_ROWS = 4;

const HINTS = {
  loading: '불러오는 중…',
  watching: '탭 / 끄덕임: 새로고침',
  board: '탭 / 끄덕임: 새로고침',
  alarm: '탭 / 끄덕임: 알람 끄기',
  error: '탭 / 끄덕임: 다시 시도'
};

function normalizeInput(query) {
  const input = query && typeof query === 'object' && !Array.isArray(query) ? query : {};
  const arsId = typeof input.arsId === 'string' ? input.arsId.trim() :
    typeof input.arsId === 'number' ? String(input.arsId).padStart(5, '0') : '';
  if (!/^[0-9]{5}$/.test(arsId)) {
    return { valid: false, message: '정류소 번호(5자리)를 말해 주세요.' };
  }
  let routeNo = '';
  if (input.routeNo !== undefined && input.routeNo !== null) {
    routeNo = String(input.routeNo).trim().replace(/번$/, '');
    if (routeNo.length > 12) {
      return { valid: false, message: '노선 번호가 올바르지 않습니다.' };
    }
  }
  let alertMinutes = DEFAULT_ALERT_MINUTES;
  if (input.alertMinutes !== undefined && input.alertMinutes !== null && input.alertMinutes !== '') {
    const n = Number(input.alertMinutes);
    if (!Number.isInteger(n) || n < 1 || n > MAX_ALERT_MINUTES) {
      return { valid: false, message: '알림 시간은 1~60분으로 말해 주세요.' };
    }
    alertMinutes = n;
  }
  return { valid: true, arsId, routeNo, alertMinutes };
}

// 도착 예정 시간(초). 알 수 없거나 운행하지 않으면 null.
function etaSeconds(traTime, arrmsg) {
  const msg = typeof arrmsg === 'string' ? arrmsg : '';
  if (/운행종료|출발대기|정보없음|도착정보 없음/.test(msg)) return null;
  if (/곧 도착/.test(msg)) return 0;
  const t = Number(traTime);
  if (Number.isFinite(t) && t > 0) return t;
  const m = msg.match(/(\d+)분/);
  const s = msg.match(/(\d+)초/);
  if (m || s) return (m ? Number(m[1]) * 60 : 0) + (s ? Number(s[1]) : 0);
  return null;
}

function stopsAway(arrmsg) {
  const m = typeof arrmsg === 'string' ? arrmsg.match(/\[(\d+)번째 전\]/) : null;
  return m ? Number(m[1]) : null;
}

function shortMessage(arrmsg, eta) {
  if (eta === 0) return '곧 도착';
  if (eta === null) {
    const msg = typeof arrmsg === 'string' ? arrmsg.trim() : '';
    return msg ? msg.replace(/\[.*?\]/g, '').trim() : '정보 없음';
  }
  const minutes = Math.floor(eta / 60);
  return minutes < 1 ? '1분 미만' : minutes + '분';
}

function parseResponse(json) {
  if (!json || typeof json !== 'object') throw new Error('응답 형식 오류');
  if (json.status === 401 || json.error) {
    throw new Error('인증키 오류: ' + (json.message || json.error));
  }
  const header = json.msgHeader || {};
  const code = String(header.headerCd === undefined ? '' : header.headerCd);
  if (code === '4') return { stationName: '', items: [] };
  if (code !== '0') throw new Error(header.headerMsg || ('API 오류 ' + code));
  const body = json.msgBody || {};
  let list = body.itemList || [];
  if (!Array.isArray(list)) list = [list];
  const items = list.map((it) => {
    const eta1 = etaSeconds(it.traTime1, it.arrmsg1);
    const eta2 = etaSeconds(it.traTime2, it.arrmsg2);
    return {
      routeNo: String(it.rtNm || it.busRouteAbrv || '').trim(),
      direction: String(it.adirection || '').trim(),
      eta1,
      eta2,
      msg1: shortMessage(it.arrmsg1, eta1),
      msg2: shortMessage(it.arrmsg2, eta2),
      stops1: stopsAway(it.arrmsg1),
      vehicle1: String(it.vehId1 || it.plainNo1 || '')
    };
  });
  const stationName = list.length ? String(list[0].stNm || '').trim() : '';
  return { stationName, items };
}

function sameRoute(a, b) {
  return a.replace(/\s/g, '').toUpperCase() === b.replace(/\s/g, '').toUpperCase();
}

function clock(date) {
  return String(date.getHours()).padStart(2, '0') + ':' +
    String(date.getMinutes()).padStart(2, '0') + ':' +
    String(date.getSeconds()).padStart(2, '0');
}

function withTimeout(promise, ms) {
  return new Promise((resolve, reject) => {
    const id = setTimeout(() => reject(new Error('응답 시간 초과')), ms);
    promise.then(
      (v) => { clearTimeout(id); resolve(v); },
      (e) => { clearTimeout(id); reject(e); }
    );
  });
}

function speak(text) {
  try {
    if (typeof speechSynthesis !== 'undefined' && typeof SpeechSynthesisUtterance !== 'undefined') {
      speechSynthesis.speak(new SpeechSynthesisUtterance(text), 'immediate');
      return true;
    }
  } catch (e) {
    // 음성이 실패해도 화면 알람은 유지합니다.
  }
  return false;
}

export default {
  data: {
    state: 'loading',
    arsId: '',
    routeNo: '',
    alertMinutes: DEFAULT_ALERT_MINUTES,
    stationName: '',
    headline: '',
    primaryEta: '--',
    secondaryEta: '',
    stopsText: '',
    direction: '',
    board: [],
    message: '',
    updatedAt: '',
    stale: false,
    hint: HINTS.loading
  },

  onLoad(query) {
    this._pollId = null;
    this._visible = false;
    this._seq = 0;
    this._alertedVehicle = null;
    this._alertArmed = true;
    if (typeof this.enableWorldAwareness === 'function') this.enableWorldAwareness();

    const input = normalizeInput(query);
    if (!input.valid) {
      this._fatal = true;
      this.setData({ state: 'error', message: input.message, hint: '대화로 정류소 번호를 알려 주세요' });
      return;
    }
    if (!SERVICE_KEY) {
      this._fatal = true;
      this.setData({
        state: 'error',
        arsId: input.arsId,
        message: 'API 인증키가 설정되지 않았습니다. index.ink의 SERVICE_KEY를 채워 주세요.',
        hint: ''
      });
      return;
    }
    this._fatal = false;
    this.setData({
      arsId: input.arsId,
      routeNo: input.routeNo,
      alertMinutes: input.alertMinutes,
      headline: input.routeNo ? input.routeNo + '번' : '도착 안내',
      hint: HINTS.loading
    });
  },

  onShow() {
    this._visible = true;
    if (this._fatal) return;
    this.refresh();
    this._startPolling();
  },

  onHide() {
    this._visible = false;
    this._stopPolling();
  },

  onUnload() {
    this._visible = false;
    this._stopPolling();
    this._seq += 1; // 진행 중 응답 무시
  },

  onKeyUp(event) {
    if (!event || (event.code !== 'Enter' && event.code !== 'GlobalHook')) return;
    if (this._fatal) return;
    if (typeof event.preventDefault === 'function') event.preventDefault();
    this.primaryAction();
  },

  onHeadGesture(event) {
    if (!this._visible || !event || event.gesture !== 'nod' || this._fatal) return;
    this.primaryAction();
  },

  primaryAction() {
    if (this.data.state === 'alarm') {
      this.dismissAlarm();
    } else {
      this.refresh();
    }
  },

  dismissAlarm() {
    if (this.data.state !== 'alarm') return;
    this.setData({ state: 'watching', hint: HINTS.watching });
  },

  _startPolling() {
    if (this._pollId !== null) return;
    this._pollId = setInterval(() => this.refresh(), POLL_INTERVAL_MS);
  },

  _stopPolling() {
    if (this._pollId === null) return;
    clearInterval(this._pollId);
    this._pollId = null;
  },

  async refresh() {
    if (this._fatal) return;
    const seq = ++this._seq;
    const url = API_URL + '?serviceKey=' + SERVICE_KEY +
      '&arsId=' + this.data.arsId + '&resultType=json';
    try {
      const response = await withTimeout(fetch(url), REQUEST_TIMEOUT_MS);
      const json = await response.json();
      if (seq !== this._seq) return; // 더 최신 요청이 있음
      this._apply(parseResponse(json));
    } catch (err) {
      if (seq !== this._seq) return;
      const hasData = this.data.updatedAt !== '';
      this.setData({
        state: hasData && this.data.state !== 'error' ? this.data.state : 'error',
        stale: hasData,
        message: (err && err.message) || '네트워크 오류',
        hint: hasData ? '갱신 실패 · 30초 후 재시도' : HINTS.error
      });
    }
  },

  _apply(result) {
    const now = clock(new Date());
    const routeNo = this.data.routeNo;
    const base = { stationName: result.stationName, updatedAt: now, stale: false, message: '' };

    if (!routeNo) {
      const board = result.items
        .slice()
        .sort((a, b) => (a.eta1 === null ? 1e9 : a.eta1) - (b.eta1 === null ? 1e9 : b.eta1))
        .slice(0, MAX_BOARD_ROWS)
        .map((it) => ({ routeNo: it.routeNo, msg1: it.msg1, msg2: it.msg2 }));
      this.setData(Object.assign(base, {
        state: board.length ? 'board' : 'error',
        board,
        message: board.length ? '' : '이 정류소의 도착 정보가 없습니다.',
        hint: board.length ? HINTS.board : HINTS.error
      }));
      return;
    }

    const bus = result.items.find((it) => sameRoute(it.routeNo, routeNo));
    if (!bus) {
      this.setData(Object.assign(base, {
        state: 'error',
        message: '이 정류소(' + this.data.arsId + ')에 ' + routeNo + '번 버스가 없습니다.',
        hint: HINTS.error
      }));
      return;
    }

    const patch = Object.assign(base, {
      primaryEta: bus.msg1,
      secondaryEta: '다음 ' + bus.msg2,
      stopsText: bus.stops1 !== null ? bus.stops1 + '정류장 전' : '',
      direction: bus.direction ? bus.direction + ' 방면' : ''
    });

    const within = bus.eta1 !== null && bus.eta1 <= this.data.alertMinutes * 60;
    // 버스가 기준 밖으로 벗어나거나 다른 차량이 첫 번째가 되면 다시 알릴 수 있게 합니다.
    if (!within || (bus.vehicle1 && bus.vehicle1 !== this._alertedVehicle)) {
      this._alertArmed = true;
    }

    if (within && this._alertArmed) {
      this._alertArmed = false;
      this._alertedVehicle = bus.vehicle1 || null;
      this.setData(Object.assign(patch, { state: 'alarm', hint: HINTS.alarm }));
      speak(routeNo + '번 버스가 ' + (bus.eta1 === 0 ? '곧 도착합니다.' : bus.msg1 + ' 후 도착합니다.'));
      return;
    }

    const keepAlarm = this.data.state === 'alarm' && within;
    this.setData(Object.assign(patch, {
      state: keepAlarm ? 'alarm' : 'watching',
      hint: keepAlarm ? HINTS.alarm : HINTS.watching
    }));
  }
};
</script>

<page class="shell state-{{state}}">
  <view class="surface">
    <view class="topline">
      <text class="eyebrow">정류소 {{arsId}}</text>
      <text class="station">{{stationName}}</text>
    </view>
    <view class="divider"></view>

    <view class="content" ink:if="{{state === 'watching' || state === 'alarm'}}">
      <view class="route-row">
        <text class="route">{{headline}}</text>
        <text class="badge" ink:if="{{state === 'alarm'}}">도착 알림</text>
        <text class="badge-quiet" ink:else>{{alertMinutes}}분 전 알림</text>
      </view>
      <text class="eta">{{primaryEta}}</text>
      <view class="meta-row">
        <text class="meta">{{stopsText}}</text>
        <text class="meta">{{secondaryEta}}</text>
      </view>
      <text class="meta expanded-only">{{direction}}</text>
    </view>

    <view class="content" ink:elif="{{state === 'board'}}">
      <view class="board-row" ink:for="{{board}}" ink:key="routeNo">
        <text class="board-route">{{item.routeNo}}</text>
        <text class="board-eta">{{item.msg1}}</text>
        <text class="board-next expanded-only">{{item.msg2}}</text>
      </view>
    </view>

    <view class="content" ink:elif="{{state === 'loading'}}">
      <text class="message">도착 정보를 불러오는 중…</text>
    </view>

    <view class="content" ink:else>
      <text class="route">확인 필요</text>
      <text class="message">{{message}}</text>
    </view>

    <view class="footer">
      <text class="hint">{{hint}}</text>
      <text class="updated" ink:if="{{updatedAt}}">{{stale ? '마지막 ' : ''}}{{updatedAt}}</text>
    </view>
    <view class="actions expanded-only" ink:if="{{state !== 'loading'}}">
      <button class="action" ink:if="{{state === 'alarm'}}" bindtap="dismissAlarm">알람 끄기</button>
      <button class="action" ink:else bindtap="refresh">새로고침</button>
    </view>
  </view>
</page>

<style>
.shell {
  width: 100%;
  height: 100%;
  padding: 12px 16px;
  box-sizing: border-box;
  color: #40ff5e;
  background-color: #000000;
}

.surface {
  display: flex;
  flex-direction: column;
  width: 100%;
  height: 100%;
  padding: 14px 16px;
  box-sizing: border-box;
  border: 1px solid rgba(64, 255, 94, 0.32);
  border-radius: 6px;
  overflow: hidden;
}

.state-alarm .surface { border: 2px solid #40ff5e; }

.topline, .route-row, .meta-row, .footer, .board-row, .actions {
  display: flex;
  flex-direction: row;
  align-items: center;
}

.topline, .meta-row, .footer { justify-content: space-between; }

.eyebrow { font-size: 12px; line-height: 16px; color: rgba(64, 255, 94, 0.72); }

.station {
  font-size: 14px;
  line-height: 18px;
  color: #b8ffc3;
  overflow: hidden;
  height: 18px;
  max-width: 260px;
}

.divider {
  flex-shrink: 0;
  height: 1px;
  margin-top: 8px;
  background-color: rgba(64, 255, 94, 0.24);
}

.content {
  display: flex;
  flex-direction: column;
  flex: 1 1 auto;
  min-height: 0;
  justify-content: center;
}

.route { font-size: 20px; line-height: 24px; color: #b8ffc3; }

.badge {
  margin-left: 10px;
  padding: 2px 6px;
  font-size: 12px;
  line-height: 16px;
  color: #000000;
  background-color: #40ff5e;
  border-radius: 4px;
}

.badge-quiet {
  margin-left: 10px;
  padding: 2px 6px;
  font-size: 12px;
  line-height: 16px;
  border: 1px solid rgba(64, 255, 94, 0.4);
  border-radius: 4px;
}

.eta { margin-top: 4px; font-size: 56px; line-height: 62px; color: #40ff5e; }

.meta { margin-top: 4px; font-size: 13px; line-height: 17px; color: rgba(184, 255, 195, 0.76); }

.board-row { padding: 5px 0; border-bottom: 1px solid rgba(64, 255, 94, 0.16); }
.board-route { width: 120px; font-size: 18px; line-height: 22px; color: #b8ffc3; }
.board-eta { width: 120px; font-size: 18px; line-height: 22px; color: #40ff5e; }
.board-next { font-size: 13px; line-height: 17px; color: rgba(64, 255, 94, 0.72); }

.message { margin-top: 6px; font-size: 15px; line-height: 21px; color: #b8ffc3; }

.footer { flex-shrink: 0; padding-top: 8px; }
.hint { font-size: 12px; line-height: 16px; color: rgba(64, 255, 94, 0.72); }
.updated { font-size: 12px; line-height: 16px; color: rgba(64, 255, 94, 0.6); }

.actions { flex-shrink: 0; padding-top: 8px; }
.action {
  min-width: 96px;
  padding: 6px 10px;
  border: 1px solid rgba(64, 255, 94, 0.56);
  border-radius: 4px;
  color: #40ff5e;
  background-color: rgba(64, 255, 94, 0.08);
}

@media (target: _current) {
  .shell { padding: 6px; }
  .surface { padding: 10px 12px; }
  .expanded-only { display: none; }
  .eta { font-size: 44px; line-height: 48px; }
}

@media (target: _blank) {
  .expanded-only { display: flex; }
}
</style>
