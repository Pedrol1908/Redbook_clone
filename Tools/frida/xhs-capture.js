// XHSClone 抓包脚本
// 用法：frida -U -f com.xingin.discover -l xhs-capture.js --no-pause
// 产物：/var/mobile/Media/xhs-capture.jsonl（用 ifuse / Filza / scp 取回）
// 目的：拿到真实请求的 header 与 body，判断签名能不能固化成模板。

var OUT = '/var/mobile/Media/xhs-capture.jsonl';
var TARGET = 'xiaohongshu.com';

function append(obj) {
    try {
        var f = new File(OUT, 'a');
        f.write(JSON.stringify(obj) + '\n');
        f.flush();
        f.close();
    } catch (e) {
        console.log('[xhs] write fail: ' + e);
    }
}

function headerDict(req) {
    var out = {};
    try {
        var all = req.allHTTPHeaderFields();
        if (all) {
            var keys = all.allKeys();
            for (var i = 0; i < keys.count(); i++) {
                var k = keys.objectAtIndex_(i).toString();
                out[k] = all.objectForKey_(k).toString();
            }
        }
    } catch (e) {}
    return out;
}

function bodyString(req) {
    try {
        var data = req.HTTPBody();
        if (!data) return '';
        var s = data.base64EncodedStringWithOptions_(0).toString();
        return s;
    } catch (e) {
        return '';
    }
}

function dump(req, source) {
    try {
        var url = req.URL().absoluteString().toString();
        if (url.indexOf(TARGET) < 0) return;
        append({
            t: Date.now(),
            source: source,
            method: req.HTTPMethod().toString(),
            url: url,
            headers: headerDict(req),
            body: bodyString(req)
        });
    } catch (e) {}
}

if (ObjC.available) {
    var session = ObjC.classes.NSURLSession;
    if (session) {
        ['- dataTaskWithRequest:', '- dataTaskWithRequest:completionHandler:'].forEach(function (sel) {
            try {
                if (!session[sel]) return;
                Interceptor.attach(session[sel].implementation, {
                    onEnter: function (args) {
                        dump(new ObjC.Object(args[2]), sel);
                    }
                });
                console.log('[xhs] hooked ' + sel);
            } catch (e) {
                console.log('[xhs] hook fail ' + sel + ': ' + e);
            }
        });
    }

    // 兜底：有些请求走 NSMutableURLRequest 的 setValue，抓不到 URL 就只记头
    try {
        var mutable = ObjC.classes.NSMutableURLRequest;
        if (mutable && mutable['- setValue:forHTTPHeaderField:']) {
            Interceptor.attach(mutable['- setValue:forHTTPHeaderField:'].implementation, {
                onEnter: function (args) {
                    try {
                        var value = new ObjC.Object(args[2]).toString();
                        var field = new ObjC.Object(args[3]).toString();
                        if (/^(x-s|x-t|x-s-common|shield|xy-|x-mini-|x-legacy-)/i.test(field)) {
                            append({ t: Date.now(), source: 'setValue', field: field, value: value });
                        }
                    } catch (e) {}
                }
            });
            console.log('[xhs] hooked setValue:forHTTPHeaderField:');
        }
    } catch (e) {}

    console.log('[xhs] capturing to ' + OUT);
} else {
    console.log('[xhs] ObjC runtime unavailable');
}
