// 记录 Tailscale 进程里所有 NSBundle 本地化查询，用于找出界面实际使用的词条
if (ObjC.available) {
    var seen = {};
    function bidOf(b) {
        try { return b.bundleIdentifier ? b.bundleIdentifier.toString() : (b.bundlePath ? b.bundlePath.toString() : '?'); } catch (e) { return '?'; }
    }
    try {
        var m = ObjC.classes.NSBundle['- localizedStringForKey:value:table:'];
        Interceptor.attach(m.implementation, {
            onEnter: function (args) {
                try {
                    var b = new ObjC.Object(args[0]);
                    var id = bidOf(b);
                    if (id.indexOf('io.tailscale') !== 0 && id.indexOf('Tailscale') < 0) { this.skip = true; return; }
                    this.id = id;
                    this.key = new ObjC.Object(args[2]).toString();
                    this.val = args[3].isNull() ? '' : new ObjC.Object(args[3]).toString();
                    this.tbl = args[4].isNull() ? '' : new ObjC.Object(args[4]).toString();
                } catch (e) { this.skip = true; }
            },
            onLeave: function (ret) {
                if (this.skip) return;
                try {
                    var out = ret.isNull() ? '' : new ObjC.Object(ret).toString();
                    var sig = out + '|' + this.key;
                    if (seen[sig]) return;
                    seen[sig] = 1;
                    send({ bundle: this.id, key: this.key, value: this.val, table: this.tbl, result: out });
                } catch (e) {}
            }
        });
        send({ info: 'hook installed' });
    } catch (e) {
        send({ info: 'hook failed: ' + e });
    }
} else {
    send({ info: 'ObjC runtime unavailable' });
}