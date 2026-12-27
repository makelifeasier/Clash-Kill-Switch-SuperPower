# Included Mihomo core

The Windows installer includes a modified MetaCubeX Mihomo core based on
upstream commit af0c8cd6fe314e01cad8bb6bfbe3df717262a1a0. The modifications
implement the Global and Rule protection interlock and adaptive TCP download
buffers for eligible Windows Global connections. The patch and Windows
build script are included in the project source.

In Rule mode, this Mihomo v1.19.35 build rejects UDP traffic when the
matched outbound lacks UDP support. It skips all subsequent rules,
including DIRECT. Explicit DIRECT matches and UDP-capable proxies keep
their original behavior. Older builds require a core update for this change.

This executable is distributed under the GNU General Public License,
version 3, as reproduced in MIHOMO-LICENSE.txt. Upstream copyright and
component notices are retained in the corresponding source bundle.

For the corresponding source and its third-party notices, see the
matching GitHub release asset named
Mihomo-v1.19.35-clashkill-corresponding-source.tar.gz.
The source bundle includes the patched tree, build instructions, and
the source archives and notices of the linked dependencies.

Upstream source:
https://github.com/MetaCubeX/mihomo/tree/af0c8cd6fe314e01cad8bb6bfbe3df717262a1a0
