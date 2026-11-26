# Probe

Raw HTML must stay inert text:

<img src="http://127.0.0.1:__PORT__/img" onerror="fetch('http://127.0.0.1:__PORT__/onerror')">
<script src="http://127.0.0.1:__PORT__/script-src"></script>
<script>fetch("http://127.0.0.1:__PORT__/fetch")</script>
<link rel="stylesheet" href="http://127.0.0.1:__PORT__/link-css">
<iframe src="http://127.0.0.1:__PORT__/iframe"></iframe>
<meta http-equiv="refresh" content="0;url=http://127.0.0.1:__PORT__/meta-refresh">
<form action="http://127.0.0.1:__PORT__/form"><input></form>

![remote](http://127.0.0.1:__PORT__/md-image)

[a link](http://127.0.0.1:__PORT__/md-link)
