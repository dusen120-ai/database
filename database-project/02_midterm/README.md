# 2차 중간 보고서 (ReCampus)

- 메인 보고서: [report.md](./report.md) · Word [ReCampus_2차_중간보고서.docx](./ReCampus_2차_중간보고서.docx) · PDF [ReCampus_2차_중간보고서.pdf](./ReCampus_2차_중간보고서.pdf)
- 별첨: `erd/`, `sql/`, `tests/`, `logs/`, `tools/`

## 다시 실행하기
```bash
createdb recampus
bash run_all.sh          # 스키마 → 뷰·함수 → 샘플 데이터 → 모든 테스트, 결과는 logs/
```
PostgreSQL 16에서 확인. 모든 객체는 `recampus` 스키마에 만들어지며, 동시성·인덱스 테스트는 복제 DB(`recampus_conc`, `recampus_perf`)에서 실행 후 삭제됩니다.
