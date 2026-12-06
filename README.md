# PipeVid — Bằng chứng đo và kiểm thử (ĐATN K64, Ngô Quang Anh)

Repo này chứa **dữ liệu thô, log, ảnh chụp và công cụ đo** cho chương 3 của đồ án
"Nền tảng video theo yêu cầu và phát trực tiếp PipeVid". Mã nguồn hệ thống nằm ở các repo riêng (xem `moi_truong/NGUON_MA.md`).

- Hệ thống chạy thật: https://pipevid.quanh.top (VPS 3 vCPU Xeon 8171M, 5,8 GB RAM — chi tiết `moi_truong/VPS.txt`)
- Cách dựng lại hệ thống: `HUONG_DAN_DUNG.md`. Cách chạy từng phép đo: `tools/BENCH_README.md`, `tools/KE_HOACH_DO_B1_B2.md`
- Toàn vẹn: `sha256sum -c MANIFEST.sha256`. Token / URL ký / stream key đã che (`REDACTIONS.txt`)
- Video mẫu (fixture): mục **Release** của repo, sha256 trong `tools/FIXTURES.md`

## Đối chiếu bản Word nộp

| Vị trí trong bản Word | Minh chứng |
|---|---|
| Mục 2.2 | [Sơ đồ tổng quát 25 use case](results/2026-11-29_anh_log/hinh_trong_do_an/Hinh_2.2_so_do_use_case_25.png) |
| Mục 3.8.1–3.8.3, Bảng 3.21–3.22 | [Kiểm thử core ngày 04/12/2026](results/2026-12-04_core/) |
| Mục 3.8.1 và Phụ lục | [Phiên bản, commit và digest trên VPS ngày 06/12/2026](results/2026-12-06_core-deploy/) |

## Image core xác nhận trên VPS ngày 06/12/2026

| Thành phần | Tag image | Commit |
|---|---|---|
| Backend | 0.0.17 | `a2a21d385891` |
| Frontend | 0.0.20 | `8be1c87250fb` |
| Worker chuyển mã | 0.0.3 | `1f91a3aff84e` |

## Phiên bản dùng cho các phép đo trước khi cập nhật VPS

| Thành phần | Tag | Commit |
|---|---|---|
| backend | v0.0.16 | `a2c78bd` |
| frontend | v0.0.19 | `949beff` (sửa ABR 29/11) |
| transcode-worker | v0.0.2 | `5a98374` |
| view-sync | v0.0.3 | `116769a` |
| live-agg | v0.0.1 | `48714d9` |

## Bảng trong bản tháng 11 → bằng chứng

| Bảng (ver 3) | Nội dung | Thư mục / file |
|---|---|---|
| 3.4, 3.14 | Kiểm thử API, quyền truy cập (43/47 → 51/51) | `results/2026-11-23_vps2/A_api_acceptance.log`, `A2_api_acceptance_after_fix.log` |
| 3.5, 3.6 | B1 hàng đợi vs đồng bộ, 1/5/20 job × 3 lần | `results/2026-11-23_vps2/bench-20261123/b1_*.jsonl`, `b1_jobs_timeline.csv`, `docker_stats.csv`; chạy lại 25/11: `bench-rerun-20261125/`; giải thích `GIAI_THICH_B1_B2_23_11_2026.md` |
| 3.7 | Số worker 1/2/3 × 3 lần | `results/2026-11-25_b4_vps*/` (`b4_workers.jsonl`, `docker_stats.csv`) |
| 3.8, 3.9 | B2 đếm lượt xem Redis vs PostgreSQL, 100/500/1000 req/s × 3 | `results/2026-11-23_vps2/bench-20261123/b2_*.jsonl`, `k6_*.json`, `k6_*.client.csv.gz`, `b2_summary_corrected.json` |
| 3.10 | Chống trùng webhook, giao lại job, DLQ, live-agg sập | `results/2026-11-23_vps2/F2_*.log`, `results/2026-11-25_faults_vps/` |
| 3.12 | Độ trễ chat / tim livestream × 3 | `results/2026-11-25_live_events_vps/` |
| 3.15 | Gây lỗi chủ động F1–F6, trước / sau khi sửa | `results/2026-11-23_vps2/F*.log`, `GIAI_THICH_KET_QUA.md` |
| 3.16 | Giao diện khách, độ rộng màn hình (12/21 → 21/21) | `results/2026-11-23_vps2/ui_before/`, `ui_after/` |
| 3.17 | Mốc thời gian một lần tải lên × 3 | `results/2026-11-25_timeline/` |
| 3.18 | ABR Tự động — trước sửa (25/11) và **sau sửa (29/11)** | `results/2026-11-25_abr/`, `results/2026-11-29_abr_after/` (+ `GIAI_THICH_ABR_29_11_2026.md`) |
| 3.19 | Livestream tối thiểu (nguồn ffmpeg) | `results/2026-11-25_live_ffmpeg/` |
| PL.2 | Truy vết FR/NFR → ca kiểm thử → bằng chứng | `results/TRUY_VET_FR_NFR_TC.md` |
| mới 29/11 | FR-12 xem tiếp (8/8) | `results/2026-11-29_fr12_nfr05/` |
| mới 29/11 | **B2 đo lại với bộ tạo tải trên máy riêng** (Redis 974–999 req/s ở mức 1.000/s) | `results/2026-11-29_b2_remote/` (+ `GIAI_THICH_B2_MAY_RIENG_29_11_2026.md`) |
| mới 29/11 | FR-13 bài đăng (14/14) | `results/2026-11-29_fr13/` |

Ảnh chụp log trên VPS (Termius, có giờ chạy và tên máy): `results/2026-11-29_anh_log/`.
Log gốc trên VPS (nohup, JSONL) đúng như sinh ra: `results_vps/`. Các lần chạy hỏng được giữ lại
(ví dụ `results/2026-11-25_abr_run1_full_bw_first/`, `_run2_check_window_bug/`) và giải thích trong các file `GIAI_THICH_*`.

## Quy ước mỗi kết quả
Ngày đo · commit/tag · lệnh chạy lại (đầu mỗi log hoặc trong `tools/`) · môi trường (`moi_truong/`, `00_setup.txt`) ·
số lần đo · dữ liệu thô · tiêu chí đạt / không đạt (dòng PASS/FAIL trong log) · giới hạn (cuối các file `GIAI_THICH_*`).
