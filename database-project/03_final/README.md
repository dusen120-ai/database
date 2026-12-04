# ReCampus 3차 최종 결과물

- `report.md` 및 `ReCampus_3차_최종보고서.docx/.pdf`: 최종 보고서
- `appendix_llm_log.md`: 프롬프트 및 LLM 활용 기록 (별첨 N)

## 필요 환경

- PostgreSQL 16 (확장 `pg_trgm`), 로컬 서버에 `psql`로 접속 가능해야 한다.
- Python 3.11 이상: `pip install psycopg[binary] flask pytest pandas matplotlib`

## 전체 재실행

```bash
bash run_all.sh
```

샘플 데이터 생성 → 스키마·함수·데이터 적재 → 쿼리·무결성·트랜잭션·동시성 테스트 → 인덱스 실험(복사 DB) → 쓰기 비용 → pytest → 분석·그래프 순으로 실행하고, 결과를 `logs/`에 저장한다. (약 30초)

## 웹 화면 실행

```bash
python3 -m app.web          # http://localhost:5000
```

접속 정보는 환경 변수 `RECAMPUS_DSN`으로 바꿀 수 있다. 기본값은 로컬 개발용 계정 `recampus_web`이다. 로그인은 구현하지 않았고, 주소에 `?as=회원번호`를 붙여 현재 사용자를 고른다.

## 폴더

| 폴더 | 내용 |
|---|---|
| `sql/` | DDL, 뷰·함수·트리거·권한, 샘플 데이터, 쿼리, 테스트, 인덱스 실험 |
| `tests/` | 동시성·쓰기 비용 셸 스크립트 |
| `app/` | psycopg 서비스 계층, Flask 웹, pytest |
| `analysis/` | pandas 분석, 그래프 |
| `tools/` | 데이터 생성기, ERD·보고서 변환 도구 |
| `erd/`, `screens/`, `logs/` | ERD, 실행 화면, 실행 로그 |
