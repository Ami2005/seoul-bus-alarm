# 서울 버스 알람 (Seoul Bus Alarm) — Rokid AIUI Agent

서울 버스 정류소 고유번호(ARS ID 5자리)로 실시간 도착 정보를 보여 주고, 지정한 노선 버스가 설정한 시간 안으로 다가오면 화면과 음성으로 알려 주는 Rokid Glasses용 AIUI Agent입니다.

- Target: AIUI `>=0.18.0` (written against 0.19 docs)
- AIUI project directory: `/` (this repository root)

## API key

이 저장소에는 API 키가 들어 있지 않습니다. AIUI Studio로 가져온 뒤 **Code** 탭에서 `pages/index/index.ink` 맨 위의 `SERVICE_KEY`에 공공데이터포털(data.go.kr) "서울특별시_정류소정보조회 서비스" 인증키(Encoding 키)를 넣으세요. 키를 이 저장소에 커밋하지 마세요.

## 사용 예

- `02145 정류장 472번 오면 알려줘`
- `정류장 23290, 6411번 5분 전에 알려줘`
- `정류장 02145 도착 정보`

알람은 페이지가 열려 있는 동안 동작합니다. 터치패드 탭 또는 끄덕임으로 알람을 끄거나 새로고침합니다.

## Data source

서울특별시 버스정보시스템 Open API `getStationByUid` (`http://ws.bus.go.kr/api/rest/stationinfo/getStationByUid`).
