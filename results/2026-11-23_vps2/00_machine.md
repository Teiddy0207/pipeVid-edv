# Cấu hình máy đo — VPS2 — 2026-11-23T10:07:46+07:00

## lscpu
CPU(s):                               3
Model name:                           Intel(R) Xeon(R) Platinum 8171M CPU @ 2.60GHz
BIOS Model name:                      RHEL 7.6.0 PC (i440FX + PIIX, 1996)  CPU @ 2.0GHz
Thread(s) per core:                   1
Socket(s):                            3
Hypervisor vendor:                    KVM
Virtualization type:                  full

## RAM / swap
               total        used        free      shared  buff/cache   available
Mem:           5.8Gi       1.1Gi       229Mi        25Mi       4.8Gi       4.7Gi
Swap:          2.0Gi       268Ki       2.0Gi

## Disk
Filesystem      Size  Used Avail Use% Mounted on
/dev/vda1        40G   11G   28G  27% /

## OS / kernel
Ubuntu 24.04.5 LTS
6.8.0-31-generic

## Docker
Docker version 29.10.0, build fdd4b8e
Docker Compose version v5.8.0

## nginx
nginx version: nginx/1.24.0 (Ubuntu)

## Images (name, digest)
pipevid-srs-1  ossrs/srs:5  ossrs/srs@sha256:5ed957dbebc48da42e928cebbc9446bced1c5afc58f816e122ce36d370af0113
pipevid-frontend-1  ghcr.io/teiddy0207/pipevid-frontend:0.0.17  ghcr.io/teiddy0207/pipevid-frontend@sha256:16caa28416ec5bc547d085640cda21db5b6ace722d8796096be9837338c052fd
pipevid-transcode-worker-1  ghcr.io/teiddy0207/pipevid-transcode-worker:0.0.1  ghcr.io/teiddy0207/pipevid-transcode-worker@sha256:75e0e5a8ddb7d09f62368d4124bc1899f79a6edb3c70ae73526c738831d7537a
pipevid-live-agg-1  ghcr.io/teiddy0207/pipevid-live-agg:0.0.1  ghcr.io/teiddy0207/pipevid-live-agg@sha256:9f95db1f998cfcfe2e8399aa82b70ea12e67ab5552ace3d46c46e07274d1b2ec
pipevid-view-sync-1  ghcr.io/teiddy0207/pipevid-view-sync:0.0.2  ghcr.io/teiddy0207/pipevid-view-sync@sha256:f5a8c5c69a82e20b0c121d206f9ac52b47f8ee303c94a25483f8396e0737983b
pipevid-app-1  ghcr.io/teiddy0207/pipevid-backend:0.0.13  ghcr.io/teiddy0207/pipevid-backend@sha256:45c10c43e382046f2502cebdf813f857e0d540c04ee7d382d1cd0293fdc9f8d6
pipevid-db-1  postgres:18.4-alpine  postgres@sha256:9a8afca54e7861fd90fab5fdf4c42477a6b1cb7d293595148e674e0a3181de15
pipevid-redis-1  redis:7-alpine  redis@sha256:7f7d30b7fdd09467bac58198a1f166dd69789d348d4fe859cccb20e0cf287fbe
pipevid-nats-1  nats:2.14-alpine  nats@sha256:311da47e2f31c26e99c623cd78d486a1e8ab039c49b32652770bb91a4f70512e
pipevid-minio-1  ghcr.io/teiddy0207/minio:RELEASE.2025-01-20T14-49-07Z  ghcr.io/teiddy0207/minio@sha256:03a0bdbcefdac884210e9a5881085fb9b1c555e292a83987e5e110368f78ab96
komodo-periphery-1  ghcr.io/moghtech/komodo-periphery:2  ghcr.io/moghtech/komodo-periphery@sha256:fb4b52961fcce7a31e3776930e422967b6640f653de876f59f26dea243e29beb
komodo-core-1  ghcr.io/moghtech/komodo-core:2  ghcr.io/moghtech/komodo-core@sha256:91b2afd7b3bb2abea0ebd3046d65ec457eb1f3d505868d1d60cb0f8562490ef9
komodo-mongo-1  mongo:8  mongo@sha256:747773029b84309981a3624a1af64ffc8c4d792283cc0834f26fe01fc6d28b34

## Container limits
pipevid-srs-1 NanoCpus=0 CpuShares=0 Memory=0
pipevid-frontend-1 NanoCpus=0 CpuShares=0 Memory=0
pipevid-transcode-worker-1 NanoCpus=2000000000 CpuShares=512 Memory=0
pipevid-live-agg-1 NanoCpus=0 CpuShares=0 Memory=0
pipevid-view-sync-1 NanoCpus=0 CpuShares=0 Memory=0
pipevid-app-1 NanoCpus=0 CpuShares=0 Memory=0
pipevid-db-1 NanoCpus=0 CpuShares=0 Memory=0
pipevid-redis-1 NanoCpus=0 CpuShares=0 Memory=0
pipevid-nats-1 NanoCpus=0 CpuShares=0 Memory=0
pipevid-minio-1 NanoCpus=0 CpuShares=0 Memory=0

## FFmpeg trong transcode-worker
ffmpeg version 7.0.2-static https://johnvansickle.com/ffmpeg/  Copyright (c) 2000-2024 the FFmpeg developers

## CPU steal / idle (vmstat 1 10)
procs -----------memory---------- ---swap-- -----io---- -system-- -------cpu-------
 r  b   swpd   free   buff  cache   si   so    bi    bo   in   cs us sy id wa st gu
 1  0    268 234216  62660 4984772    0    0   174  2748 1654    8  3  2 95  0  0  0
 0  0    268 242028  62660 4984816    0    0     0     0  782 1454  1  0 99  0  0  0
 0  0    268 241804  62668 4984812    0    0     0   116 1632 2734  3  2 96  0  0  0
 0  0    268 241804  62668 4984820    0    0     0     4  912 1523  0  1 99  0  0  0
 0  0    268 241804  62668 4984820    0    0     0     0  659 1204  1  0 99  0  0  0
 0  0    268 241804  62668 4984824    0    0     0    48  681 1249  1  0 99  0  0  0
 0  0    268 241804  62672 4984824    0    0     0   108  793 1410  0  0 99  0  0  0
 0  0    268 241300  62672 4984828    0    0     0    12 1686 2905  3  2 95  0  0  0
 0  0    268 241300  62672 4984832    0    0     0     0  693 1272  0  0 99  0  0  0
 0  0    268 241300  62672 4984832    0    0     0     8  703 1313  1  0 99  0  0  0
