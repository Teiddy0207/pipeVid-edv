# PipeVid — Triển khai và kiểm lại T04, T06 trên VPS

Ngày 06/12/2026, UTC+07:00. Hệ thống thử là VPS production `pipevid.quanh.top`. Komodo báo triển khai hoàn tất, health backend HTTP 200, và chỉ hai container app/frontend đổi ID.

| Thành phần | Image | Commit | Digest SHA-256 |
|---|---|---|---|
| Backend | 0.0.18 | `ff5f8fab3724` | `4c18263e5aec78b03231a54971f05515a73e04ba292b68ba1539e4081e652afb` |
| Frontend | 0.0.21 | `8ee5ab769867` | `22eadf791ecc591bde6a5ef07f0f05ac2403e7f3f65d8eb1474b67ab985debc7` |
| Transcode worker | 0.0.3 | `1f91a3aff84e` | `ab088e9e38d982454fbbc253ade1ddb7b5626d601c1342379094c8256c7cf5f2` |

[Komodo rollout](komodo-release.log) · [Xác minh VPS](vps-after.log) · [Đối chiếu phạm vi](container-scope.log) · [Hai image rollback](rollback-images.log)

| Ca | Trạng thái | Kết quả |
|---|---|---|
| T04 | PASS | GET, reset và Studio trả `rtmp://pipevid.quanh.top:1935/live`. OBS kết nối nguyên địa chỉ API cung cấp và Chrome phát HLS. |
| T06 | PASS | 5/5 lượt UI trong 2.000 ms. Cận trên đến DOM cao nhất 280 ms. WebSocket kết nối lại và giữ tổng 5. |

[Chi tiết và số liệu](TEST_RESULTS.md) · [Regression cô lập trước triển khai](../2026-12-06_core-fixes/TEST_RESULTS.md) · [Minh chứng gốc 7e2045d](../2026-12-06_core-final/TEST_RESULTS.md)
