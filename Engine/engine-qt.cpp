/*
   Project: WebBrowser
   Module:  the engine, with Qt WebEngine

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

// It understands the same orders as engine.c, that does it with WebKitGTK: the browser does not know which
// of the two there is. FreeBSD keeps this one up to date.

#include <QtWidgets>
#include <QQuickWidget>
#include <QtWebEngineCore>
#include <QtWebEngineWidgets>
#include <xcb/xcb.h>
#include <fcntl.h>
#include <memory>
#include <sys/resource.h>
#include <thread>
#include <unistd.h>

enum { FirstOwn = 1000000 };
static int out = 1, nextPage = FirstOwn, nextWaiting = 1;

static void say(const QString &what, int number, const QStringList &parts = {}) {
    QString line = what + '\t' + QString::number(number);
    for (QString part : parts)
        line += '\t' + part.replace('\\', "\\\\").replace('\n', "\\n").replace('\t', "\\t");
    QByteArray bytes = (line + '\n').toUtf8();
    for (qsizetype done = 0; done < bytes.size();) {
        ssize_t n = write(out, bytes.constData() + done, bytes.size() - done);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return;
        done += n;
    }
}

static QWebEngineProfile *normal, *hidden;
static QString agent;
static QStringList agents;
static QHash<int, std::function<void(const QStringList &)>> waiting;
static QHash<int, QWebEngineDownloadRequest *> downloads;

static QStringList allowed;
static bool autoplay;
static QSet<QString> trusted, origins;
// The sites that were deleted, and not seen again.
static QSet<QString> emptied;

// The site or one inside it: www.example.com is of example.com, myexample.com is not.
static bool isInside(const QString &host, const QString &site) {
    return !site.isEmpty() && host.endsWith(site)
        && (host.size() == site.size() || host[host.size() - site.size() - 1] == '.');
}

static bool isInside(const QString &host, const QSet<QString> &sites) {
    for (qsizetype i = 0; i >= 0 && !sites.isEmpty();) {
        if (sites.contains(host.mid(i))) return true;
        qsizetype dot = host.indexOf('.', i);
        i = dot < 0 ? -1 : dot + 1;
    }
    return false;
}

static bool isAllowed(const QString &host) {
    for (const QString &site : allowed) if (isInside(host, site)) return true;
    return false;
}

static QString agentFor(const QUrl &url) {
    QString name = agent, host = url.host();
    qsizetype longest = 0;
    for (const QString &line : agents) {
        QString site = line.section(' ', 0, 0);
        if (site.size() <= longest || !isInside(host, site)) continue;
        longest = site.size();
        name = line.section(' ', 1);
    }
    return name;
}

// MARK: - Advertisements

// The rules are those that the browser makes for WebKit, that are read here. They are tens of thousands:
// each one is kept under four letters that its addresses must have, and only a few are compared.
struct Rule {
    QString expression;
    mutable QRegularExpression made;
    bool cased = false, inside = false, allows = false;
    int party = 0;
    QSet<QString> in, out, kinds;
};

struct Filter {
    std::vector<Rule> rules;
    QHash<quint64, std::vector<int>> under;
    std::vector<int> rest;
    QString hiding;
    QList<std::pair<QString, QSet<QString>>> unless;
    QHash<QString, QStringList> of;
};

static std::shared_ptr<Filter> filter;
static QString wantedFilter;
// The pages asked for while the list is read, so that none comes with advertisements.
static bool isReading;
static QList<QStringList> later;
static void obey(const QStringList &part);

static quint64 four(const QString &s, qsizetype i) {
    quint64 key = 0;
    for (int j = 0; j < 4; j++) key = key << 16 | s[i + j].unicode();
    return key;
}

// What is written as such in an expression of those of WBFilter.
static QStringList written(const QString &e) {
    QStringList all;
    QString run;
    auto end = [&] { if (run.size() > 3) all << run.toLower(); run.clear(); };
    for (qsizetype i = 0; i < e.size(); i++) {
        QChar c = e[i];
        if (c == '\\' && i + 1 < e.size()) { run += e[++i]; continue; }
        if (c == '[' || c == '(') {
            end();
            i = e.indexOf(c == '[' ? ']' : ')', i);
            if (i < 0) break;
            if (i + 1 < e.size() && (e[i + 1] == '+' || e[i + 1] == '?')) i++;
        } else if (c == '.' && i + 1 < e.size() && e[i + 1] == '*') { end(); i++; }
        else if (c == '^' || c == '$') end();
        else run += c;
    }
    end();
    return all;
}

static QSet<QString> namesIn(const QJsonValue &value) {
    QSet<QString> all;
    for (const QJsonValue &one : value.toArray()) {
        QString name = one.toString();
        all << (name.startsWith('*') ? name.mid(1) : name);
    }
    return all;
}

static std::shared_ptr<Filter> readFilter(const QString &path, QString *error) {
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly)) { *error = file.errorString(); return nullptr; }
    QJsonParseError wrong;
    const QJsonArray all = QJsonDocument::fromJson(file.readAll(), &wrong).array();
    if (wrong.error) { *error = wrong.errorString(); return nullptr; }
    auto made = std::make_shared<Filter>();
    for (const QJsonValue &one : all) {
        const QJsonObject when = one["trigger"].toObject(), what = one["action"].toObject();
        QSet<QString> in = namesIn(when["if-domain"]), out = namesIn(when["unless-domain"]);
        if (what["type"].toString() == "css-display-none") {
            QString line = what["selector"].toString() + "{display:none!important}\n";
            if (!in.isEmpty()) for (const QString &site : in) made->of[site] << line;
            else if (!out.isEmpty()) made->unless.append({ line, out });
            else made->hiding += line;
            continue;
        }
        Rule rule;
        rule.expression = when["url-filter"].toString();
        rule.cased = when["url-filter-is-case-sensitive"].toBool();
        rule.inside = !when["load-context"].toArray().isEmpty();
        rule.allows = what["type"].toString() == "ignore-previous-rules";
        QSet<QString> party = namesIn(when["load-type"]);
        rule.party = party.contains("third-party") ? 3 : party.contains("first-party") ? 1 : 0;
        rule.in = in;
        rule.out = out;
        rule.kinds = namesIn(when["resource-type"]);
        int number = int(made->rules.size());
        // The letters that fewest rules have.
        quint64 best = 0;
        size_t fewest = SIZE_MAX;
        for (const QString &run : written(rule.expression))
            for (qsizetype i = 0; i + 4 <= run.size(); i++) {
                quint64 key = four(run, i);
                auto there = made->under.constFind(key);
                size_t count = there == made->under.constEnd() ? 0 : there->size();
                if (count < fewest) { fewest = count; best = key; }
            }
        if (fewest == SIZE_MAX) made->rest.push_back(number);
        else made->under[best].push_back(number);
        made->rules.push_back(rule);
    }
    return made;
}

static void refresh();

static void goOn() {
    for (const QStringList &part : std::exchange(later, {})) obey(part);
}

static void useFilter(const QString &path) {
    wantedFilter = path;
    isReading = !path.isEmpty();
    if (!isReading) { filter.reset(); refresh(); goOn(); return; }
    // With a long list it takes a moment, and the pages do not wait.
    std::thread([path] {
        QString error;
        auto made = readFilter(path, &error);
        QMetaObject::invokeMethod(qApp, [path, made, error] {
            if (path != wantedFilter) return;
            filter = made;
            refresh();
            isReading = false;
            goOn();
            say("filter", 0, { error });
        });
    }).detach();
}

// The part of the name that somebody registers. Without the list of all of them: example.com.ec, example.co.uk.
static QString owner(const QString &host) {
    QStringList part = host.split('.');
    if (part.size() < 3 || QHostAddress().setAddress(host)) return host;
    bool two = part.last().size() == 2 && part[part.size() - 2].size() <= 3;
    return part.mid(part.size() - (two ? 3 : 2)).join('.');
}

// Whether the list of advertisements has something of this kind that a page of "top" asks for.
static bool isBlocked(const QUrl &asked, const QString &top, const QString &kind) {
    if (!filter || isAllowed(top)) return false;
    QString address = asked.toString(QUrl::FullyEncoded), small = address.toLower();
    if (!small.startsWith("http") && !small.startsWith("ws")) return false;
    int party = owner(top) == owner(asked.host()) ? 1 : 3;
    bool blocked = false;
    auto look = [&](const std::vector<int> &numbers) {
        for (int number : numbers) {
            const Rule &rule = filter->rules[number];
            // One that allows it ends the search; more that block it say nothing new.
            if ((blocked && !rule.allows) || (rule.party && rule.party != party) || !rule.kinds.contains(kind)) continue;
            if ((!rule.in.isEmpty() && !isInside(top, rule.in)) || (!rule.out.isEmpty() && isInside(top, rule.out))) continue;
            if (rule.made.pattern().isEmpty()) rule.made = QRegularExpression(rule.expression,
                rule.cased ? QRegularExpression::NoPatternOption : QRegularExpression::CaseInsensitiveOption);
            if (!rule.made.match(address).hasMatch()) continue;
            if (rule.allows) return true;
            blocked = true;
        }
        return false;
    };
    if (look(filter->rest)) return false;
    QSet<quint64> seen;
    for (qsizetype i = 0; i + 4 <= small.size(); i++) {
        quint64 key = four(small, i);
        auto there = filter->under.constFind(key);
        if (there == filter->under.constEnd() || seen.contains(key)) continue;
        seen << key;
        if (look(*there)) return false;
    }
    return blocked;
}

static bool isAdvertisement(const QWebEngineUrlRequestInfo &info) {
    using Info = QWebEngineUrlRequestInfo;
    if (!filter) return false;
    QString kind = "other";
    switch (info.resourceType()) {
        // Not the page itself, that would be left blank.
        case Info::ResourceTypeMainFrame: case Info::ResourceTypeNavigationPreloadMainFrame: return false;
        case Info::ResourceTypeSubFrame: case Info::ResourceTypeNavigationPreloadSubFrame: kind = "document"; break;
        case Info::ResourceTypeStylesheet: kind = "style-sheet"; break;
        case Info::ResourceTypeScript: case Info::ResourceTypeWorker: case Info::ResourceTypeSharedWorker:
        case Info::ResourceTypeServiceWorker: kind = "script"; break;
        case Info::ResourceTypeImage: case Info::ResourceTypeFavicon: kind = "image"; break;
        case Info::ResourceTypeFontResource: kind = "font"; break;
        case Info::ResourceTypeMedia: kind = "media"; break;
        case Info::ResourceTypeXhr: kind = "fetch"; break;
        case Info::ResourceTypePing: kind = "ping"; break;
        case Info::ResourceTypeWebSocket: kind = "websocket"; break;
        default: break;
    }
    return isBlocked(info.requestUrl(), info.firstPartyUrl().host(), kind);
}

static QString hidingFor(const QString &host) {
    if (!filter || isAllowed(host)) return QString();
    QString all = filter->hiding;
    for (const auto &one : filter->unless) if (!isInside(host, one.second)) all += one.first;
    for (qsizetype i = 0; i >= 0;) {
        all += filter->of.value(host.mid(i)).join(QString());
        qsizetype dot = host.indexOf('.', i);
        i = dot < 0 ? -1 : dot + 1;
    }
    return all;
}

static QString quoted(const QString &s) {
    QByteArray list = QJsonDocument(QJsonArray{ s }).toJson(QJsonDocument::Compact);
    return QString::fromUtf8(list.mid(1, list.size() - 2));
}

// What is asked for: without advertisements, and with the identity of each site.
class Interceptor : public QWebEngineUrlRequestInterceptor {
    void interceptRequest(QWebEngineUrlRequestInfo &info) override {
        if (isAdvertisement(info)) { info.block(true); return; }
        bool page = info.resourceType() == QWebEngineUrlRequestInfo::ResourceTypeMainFrame;
        QString name = agentFor(page || info.firstPartyUrl().isEmpty() ? info.requestUrl() : info.firstPartyUrl());
        if (!name.isEmpty()) info.setHttpHeader("User-Agent", name.toUtf8());
    }
};

static const QString where = "const top=(()=>{try{const a=location.ancestorOrigins;"
            "return a.length?new URL(a[a.length-1]).hostname:location.hostname}catch(e){return ''}})();";

static void put(QWebEngineScriptCollection *all, const QString &name, const QString &source, quint32 world) {
    // To take it away and put it again in the middle of a change of site would leave the new process without it.
    for (const QWebEngineScript &old : all->find(name)) {
        if (old.sourceCode() == source) return;
        all->remove(old);
    }
    if (source.isEmpty()) return;
    QWebEngineScript script;
    script.setName(name);
    script.setSourceCode(source);
    script.setInjectionPoint(QWebEngineScript::DocumentCreation);
    script.setWorldId(world);
    script.setRunsOnSubFrames(true);
    all->insert(script);
}

// The same for every site, that looks for its own: it goes with each process from its start.
static void identify() {
    QString own;
    // The page can also ask who it is.
    if (!agent.isEmpty() || !agents.isEmpty()) {
        QJsonArray all;
        for (const QString &line : agents) all << QJsonArray{ line.section(' ', 0, 0), line.section(' ', 1) };
        own += "(()=>{" + where + "let name=" + quoted(agent) + ",long=0;for(const [site,one] of "
            + QString::fromUtf8(QJsonDocument(all).toJson(QJsonDocument::Compact))
            + ")if(site.length>long&&(top===site||top.endsWith('.'+site))){long=site.length;name=one}"
            "if(!name)return;const say=(what,how)=>Object.defineProperty(Navigator.prototype,what,{get:()=>how,configurable:true});"
            "say('userAgent',name);say('appVersion',name.slice(name.indexOf('/')+1));"
            "if(!name.includes('Chrome/'))delete Navigator.prototype.userAgentData})();";
    }
    // Chromium lets start what has no sound; here nothing starts by itself.
    if (!autoplay) own += "(()=>{const yes=()=>navigator.userActivation.hasBeenActive,play=HTMLMediaElement.prototype.play;"
        "HTMLMediaElement.prototype.play=function(){return yes()?play.apply(this,arguments):"
        "Promise.reject(new DOMException('The person did not ask for it.','NotAllowedError'))};"
        "addEventListener('play',e=>{if(!yes()&&e.target.pause)e.target.pause()},true)})();";
    for (QWebEngineProfile *p : { normal, hidden }) put(p->scripts(), "own", own, QWebEngineScript::MainWorld);
}

class Page : public QWebEnginePage {
public:
    int number;
    bool isPrivate;
    QWebEngineView *view = nullptr;
    QWidget *plug = nullptr;
    QString prepared, at, refused;
    QString opener;           // the site that opened it, until its first page is there
    bool untold = false;      // the browser does not know of it yet
    int parent = 0;

    Page(int n, bool p) : QWebEnginePage(p ? hidden : normal), number(n), isPrivate(p) {
        view = new QWebEngineView;
        view->setPage(this);
        view->setContextMenuPolicy(Qt::NoContextMenu);
        connect(this, &QWebEnginePage::titleChanged, [this](const QString &t) { say("title", number, { t }); });
        connect(this, &QWebEnginePage::urlChanged, [this](const QUrl &u) {
            say("address", number, { u.toString(QUrl::FullyEncoded) });
            arrived(u);
            say("security", number, { u.scheme() != "https" ? "none" : trusted.contains(keyOf(u)) ? "bad" : "good" });
            tellHistory();
        });
        connect(this, &QWebEnginePage::loadStarted, [this] { say("started", number); });
        connect(this, &QWebEnginePage::loadProgress, [this](int p) { say("progress", number, { QString::number(p / 100.0) }); });
        connect(this, &QWebEnginePage::loadingChanged, [this](const QWebEngineLoadingInfo &info) {
            if (info.status() == QWebEngineLoadingInfo::LoadStartedStatus) return;
            if (url().scheme() != "about") opener.clear();
            tellHistory();
            if (info.status() == QWebEngineLoadingInfo::LoadFailedStatus && info.isErrorPage()) failed(info);
            say("finished", number);
        });
        connect(this, &QWebEnginePage::linkHovered, [this](const QString &u) { say("link", number, { u }); });
        connect(this, &QWebEnginePage::windowCloseRequested, [this] { untold ? forget() : say("close", number); });
        connect(this, &QWebEnginePage::renderProcessTerminated, [this](RenderProcessTerminationStatus s, int) {
            if (s != NormalTerminationStatus) say("crashed", number, { "failure" });
        });
        connect(this, &QWebEnginePage::fullScreenRequested, [this](QWebEngineFullScreenRequest r) {
            r.accept();
            say("full", number, { r.toggleOn() ? "1" : "0" });
        });
        connect(this, &QWebEnginePage::findTextFinished, [this](const QWebEngineFindTextResult &r) {
            say("found", number, { QString::number(r.numberOfMatches()) });
        });
        connect(this, &QWebEnginePage::certificateError, [this](QWebEngineCertificateError e) {
            if (trusted.contains(keyOf(e.url()))) { e.acceptCertificate(); return; }
            e.rejectCertificate();
            if (!e.isMainFrame()) return;
            refused = e.url().host();
            using Error = QWebEngineCertificateError;
            say("certificate", number, { e.url().toString(QUrl::FullyEncoded),
                e.type() == Error::CertificateDateInvalid ? "expired" : e.type() == Error::CertificateCommonNameInvalid ? "identity"
                : e.type() == Error::CertificateRevoked ? "revoked" : e.type() == Error::CertificateAuthorityInvalid ? "unknown" : "other" });

        });
        connect(this, &QWebEnginePage::authenticationRequired, [this](const QUrl &u, QAuthenticator *a) {
            QStringList answer = ask("login", { u.host(), a->realm(), "0" });
            if (answer.size() > 1) { a->setUser(answer[0]); a->setPassword(answer[1]); }
            else *a = QAuthenticator();
        });
        connect(this, &QWebEnginePage::permissionRequested, [this](QWebEnginePermission p) {
            auto type = p.permissionType();
            QString what = type == QWebEnginePermission::PermissionType::Geolocation ? "place"
                : type == QWebEnginePermission::PermissionType::MediaAudioCapture ? "microphone"
                : type == QWebEnginePermission::PermissionType::MediaVideoCapture
                    || type == QWebEnginePermission::PermissionType::MediaAudioVideoCapture ? "camera" : "";
            if (what.isEmpty()) { p.deny(); return; }
            int key = nextWaiting++;
            waiting[key] = [p](const QStringList &v) { v.value(0) == "1" ? p.grant() : p.deny(); };
            say("permission", number, { QString::number(key), what });
        });
        connect(this, &QWebEnginePage::pdfPrintingFinished, [this](const QString &path, bool good) {
            say("printed", number, good ? QStringList{ path, "" } : QStringList{ "", "It could not be drawn" });
        });
    }
    ~Page() override { delete plug; }

    void tellHistory() {
        say("history", number, { history()->canGoBack() ? "1" : "0", history()->canGoForward() ? "1" : "0" });
    }

    QString keyOf(const QUrl &url) { return (isPrivate ? "private " : "") + url.host(); }

    // It is the page of Chromium for errors, so that it keeps its place in the history.
    void failed(const QWebEngineLoadingInfo &info) {
        QString address = info.url().toString(QUrl::FullyEncoded), why = info.errorString();
        // What the person did not accept was already told.
        bool told = !refused.isEmpty() && refused == info.url().host();
        refused.clear();
        if (told) why = "Its certificate was not accepted.";
        else say("error", number, { address, why });
        static const QHash<QString, QString> known = {
            { "ERR_NAME_NOT_RESOLVED", "There is no site with that name." }, { "ERR_CONNECTION_REFUSED", "The site refused the connection." },
            { "ERR_CONNECTION_TIMED_OUT", "The site did not answer." }, { "ERR_TIMED_OUT", "The site did not answer." },
            { "ERR_INTERNET_DISCONNECTED", "This computer is not connected to the network." },
            { "ERR_ADDRESS_UNREACHABLE", "There is no way to reach the site." }, { "ERR_EMPTY_RESPONSE", "The site answered nothing." },
            { "ERR_TOO_MANY_REDIRECTS", "The site sends from one page to another without end." } };
        why = known.value(QString(why).remove("net::"), why.isEmpty() ? "The site did not answer." : why);
        QString text = "<head><meta charset=\"utf-8\"><title>Page Not Available</title><style>"
            "body{background:#fff0d0;color:#000;font:13px Helvetica,Arial,sans-serif;margin:0}"
            "main{max-width:480px;margin:0 auto;padding:64px 24px}"
            "h1{font:italic bold 26px Garamond,Georgia,\"Times New Roman\",serif;color:#402010}"
            "p{line-height:1.45;overflow-wrap:anywhere}</style></head>"
            "<body><main><h1>Page Not Available</h1><p><b>" + address.toHtmlEscaped() + "</b><p>" + why.toHtmlEscaped() + "</main></body>";
        runJavaScript("document.documentElement.innerHTML=" + quoted(text), QWebEngineScript::ApplicationWorld);
    }

    // What goes with every document. To go to another site Chromium starts a process before it says so,
    // with what there was for the site before: each part looks at where it is.
    void prepare(const QUrl &url, bool again = false) {
        if (!again && url.host() == prepared) return;
        prepared = url.host();
        QString hiding = hidingFor(prepared);
        if (!hiding.isEmpty()) hiding = "(()=>{" + where + "if(self.hides||top!==" + quoted(prepared) + ")return;self.hides=1;"
            "const s=new CSSStyleSheet();s.replaceSync(" + quoted(hiding) + ");"
            "const put=()=>{if(!document.adoptedStyleSheets.includes(s))document.adoptedStyleSheets=[...document.adoptedStyleSheets,s]};"
            "put();addEventListener('DOMContentLoaded',put);addEventListener('load',put)})()";
        put(&scripts(), "hiding", hiding, QWebEngineScript::ApplicationWorld);
    }

    // It is at another site: what came with it may be of the one before.
    void arrived(const QUrl &url) {
        prepare(url);
        if (!isPrivate && url.scheme().startsWith("http")) origins << url.adjusted(QUrl::RemoveUserInfo | QUrl::RemovePath | QUrl::RemoveQuery | QUrl::RemoveFragment).toString();
        if (!isPrivate) for (const QString &site : QSet<QString>(emptied)) if (isInside(url.host(), site)) emptied.remove(site);
        if (url.host() == at) return;
        at = url.host();
        for (const QWebEngineScript &script : scripts().find("hiding")) runJavaScript(script.sourceCode(), QWebEngineScript::ApplicationWorld);
    }

    bool acceptNavigationRequest(const QUrl &url, NavigationType, bool isMainFrame) override {
        if (!isMainFrame) return true;
        // Also after being sent from one address to another, that is how many of them come.
        if (!opener.isEmpty() && isBlocked(url, opener, "popup")) {
            opener.clear();
            // Not in the middle of what Chromium is doing with it.
            QTimer::singleShot(0, this, [this] { untold ? forget() : say("close", number); });
            return false;
        }
        // It may be to write in it, or to give it an address later.
        if (url.scheme() != "about") tell();
        prepare(url);
        return true;
    }

    // To the browser, that makes its window.
    void tell() {
        if (!std::exchange(untold, false)) return;
        say("made", parent, { QString::number(number) });
        // What it said before nobody heard.
        if (!title().isEmpty()) say("title", number, { title() });
    }

    void forget();

    // Qt wants the answer at once: the rest of the pages go on meanwhile.
    QStringList ask(const QString &kind, QStringList parts) {
        int key = nextWaiting++;
        QEventLoop loop;
        QStringList answer;
        waiting[key] = [&](const QStringList &v) { answer = v; loop.quit(); };
        say(kind, number, QStringList{ QString::number(key) } + parts);
        connect(this, &QObject::destroyed, &loop, &QEventLoop::quit);
        loop.exec();
        waiting.remove(key);
        return answer;
    }

    void javaScriptAlert(const QUrl &, const QString &m) override { ask("dialog", { "alert", m, "" }); }
    bool javaScriptConfirm(const QUrl &, const QString &m) override { return ask("dialog", { "confirm", m, "" }).value(0) == "1"; }
    bool javaScriptPrompt(const QUrl &, const QString &m, const QString &d, QString *r) override {
        QStringList answer = ask("dialog", { "prompt", m, d });
        *r = answer.value(1);
        return answer.value(0) == "1";
    }
    void javaScriptConsoleMessage(JavaScriptConsoleMessageLevel, const QString &, int, const QString &) override {}
    QStringList chooseFiles(FileSelectionMode mode, const QStringList &, const QStringList &) override {
        QStringList answer = ask("files", { mode == FileSelectOpenMultiple ? "1" : "0" });
        answer.removeAll(QString());
        return answer;
    }
    QWebEnginePage *createWindow(WebWindowType) override;

    xcb_window_t box = 0;

    void attach(xcb_window_t window) {
        if (plug) return;
        box = window;
        auto *c = qApp->nativeInterface<QNativeInterface::QX11Application>()->connection();
        plug = new QWidget(nullptr, Qt::FramelessWindowHint | Qt::BypassWindowManagerHint);
        auto *all = new QVBoxLayout(plug);
        all->setContentsMargins(0, 0, 0, 0);
        all->addWidget(view);
        // Qt makes the window again when the first page comes, because of how it is drawn; with
        // one of these inside it is of that kind from the start.
        auto *kind = new QQuickWidget(plug);
        kind->resize(1, 1);
        kind->lower();
        auto *g = xcb_get_geometry_reply(c, xcb_get_geometry(c, box), nullptr);
        if (g) { plug->resize(g->width, g->height); free(g); }
        plug->move(-20000, -20000);
        plug->show();
        place();
        view->setFocus();
    }

    // Inside the window of the browser.
    void place() {
        if (!plug || !plug->windowHandle()) return;
        plug->windowHandle()->setParent(QWindow::fromWinId(box));
        plug->move(0, 0);
        leaveKeys(plug->winId());
        say("plug", number, { QString::number(plug->winId()) });
    }

    // Those that X gives to what is under the mouse: the browser gives them when they are of the page.
    static void leaveKeys(xcb_window_t w) {
        auto *c = qApp->nativeInterface<QNativeInterface::QX11Application>()->connection();
        if (auto *a = xcb_get_window_attributes_reply(c, xcb_get_window_attributes(c, w), nullptr)) {
            uint32_t mask = a->your_event_mask & ~(XCB_EVENT_MASK_KEY_PRESS | XCB_EVENT_MASK_KEY_RELEASE);
            xcb_change_window_attributes(c, w, XCB_CW_EVENT_MASK, &mask);
            free(a);
        }
        if (auto *t = xcb_query_tree_reply(c, xcb_query_tree(c, w), nullptr)) {
            for (int i = 0; i < xcb_query_tree_children_length(t); i++) leaveKeys(xcb_query_tree_children(t)[i]);
            free(t);
        }
        xcb_flush(c);
    }
};

static QHash<int, Page *> pages;

// The page was clicked: the browser gives it the keys.
class Clicks : public QObject {
    bool eventFilter(QObject *object, QEvent *event) override {
        if (event->type() == QEvent::WinIdChange)
            for (Page *page : pages)
                if (page->plug == object) QTimer::singleShot(0, page, [page] { page->place(); });
        // Nobody tells Chromium that the window of the browser moved: its menus would come out where it was.
        if ((event->type() == QEvent::MouseButtonPress || event->type() == QEvent::KeyPress) && object->isWindowType())
            for (Page *page : pages)
                if (page->plug && page->plug->windowHandle() == object) {
                    auto *window = static_cast<QWindow *>(object);
                    emit window->xChanged(window->x());
                    emit window->yChanged(window->y());
                }
        if (event->type() == QEvent::MouseButtonPress && object->isWidgetType())
            for (Page *page : pages)
                if (page->plug && static_cast<QWidget *>(object)->window() == page->plug) { say("focus", page->number); break; }
        return false;
    }
};

// A link with the middle button, or with Control: only its address is wanted.
class Aside : public QWebEnginePage {
    int from;
    bool acceptNavigationRequest(const QUrl &url, NavigationType, bool) override {
        say("open", from, { url.toString(QUrl::FullyEncoded) });
        deleteLater();
        return false;
    }
public:
    Aside(QWebEngineProfile *profile, int number) : QWebEnginePage(profile), from(number) {}
};

QWebEnginePage *Page::createWindow(WebWindowType type) {
    if (type == WebBrowserBackgroundTab) return new Aside(profile(), number);
    Page *made = new Page(nextPage++, isPrivate);
    pages[made->number] = made;
    made->parent = number;
    made->untold = true;
    made->opener = url().host();
    // An advertisement has no window for a moment: it is known by its address, that comes at once.
    QTimer::singleShot(400, made, [made] { made->tell(); });
    return made;
}

void Page::forget() {
    pages.remove(number);
    deleteLater();
}

static void started(QWebEngineDownloadRequest *d) {
    int id = nextWaiting++;
    QString key = QString::number(id);
    downloads[id] = d;
    QObject::connect(d, &QWebEngineDownloadRequest::receivedBytesChanged, [d, key] {
        say("received", 0, { key, QString::number(d->receivedBytes()), QString::number(qMax(0LL, d->totalBytes())) });
    });
    QObject::connect(d, &QWebEngineDownloadRequest::isFinishedChanged, [d, key, id] {
        if (d->state() == QWebEngineDownloadRequest::DownloadCompleted) say("done", 0, { key, QString::number(d->receivedBytes()) });
        else say("undone", 0, { key, d->state() == QWebEngineDownloadRequest::DownloadCancelled ? "" : d->interruptReasonString() });
        downloads.remove(id);
    });
    say("download", 0, { key, d->url().toString(QUrl::FullyEncoded), d->suggestedFileName() });
    // Without this it is discarded when this function ends.
    d->pause();
    // The page stays where it was: its address, not that of the file.
    if (Page *page = dynamic_cast<Page *>(d->page()))
        QTimer::singleShot(100, page, [page] { say("address", page->number, { page->url().toString(QUrl::FullyEncoded) }); });
}

// For the documents that come from now on.
static void refresh() {
    identify();
    for (Page *page : pages) page->prepare(page->url(), true);
}

// MARK: - What the sites keep

static QHash<QByteArray, QNetworkCookie> cookies;
static QString place;

static QByteArray keyOf(const QNetworkCookie &c) { return c.name() + '\t' + c.domain().toUtf8() + '\t' + c.path().toUtf8(); }
static QString siteOf(const QNetworkCookie &c) { return c.domain().startsWith('.') ? c.domain().mid(1) : c.domain(); }

static void tellSites() {
    QSet<QString> all;
    for (const QNetworkCookie &c : cookies) all << siteOf(c);
    // Their names are https_www.example.com_0.indexeddb.leveldb.
    for (const QString &name : QDir(place + "/IndexedDB").entryList(QDir::Dirs | QDir::NoDotAndDotDot))
        if (name.startsWith("http") && !isInside(name.section('_', 1, 1), emptied)) all << name.section('_', 1, 1);
    QStringList names(all.begin(), all.end());
    names.removeAll(QString());
    names.sort();
    say("sites", 0, { names.join('\n') });
}

// What is not a cookie only a page of the site can delete: an empty one with its address.
static void emptySite(const QString &site) {
    // To look at its data bases leaves a directory with none.
    emptied << site;
    QSet<QString> all = { "https://" + site, "https://www." + site };
    // Those of this session, that may have a number of port or be inside it.
    for (const QString &one : origins) if (isInside(QUrl(one).host(), site)) all << one;
    for (const QString &one : all) {
        auto *page = new QWebEnginePage(normal);
        // To ask for its icon would bring a cookie again.
        page->settings()->setAttribute(QWebEngineSettings::AutoLoadIconsForPage, false);
        QObject::connect(page, &QWebEnginePage::loadFinished, page, [page] {
            page->runJavaScript("localStorage.clear();indexedDB.databases().then(l=>l.forEach(d=>indexedDB.deleteDatabase(d.name)));"
                "self.caches&&caches.keys().then(l=>l.forEach(k=>caches.delete(k)));navigator.serviceWorker&&"
                "navigator.serviceWorker.getRegistrations().then(l=>l.forEach(r=>r.unregister()));1", [page](const QVariant &) {
                QTimer::singleShot(2000, page, &QObject::deleteLater);
            });
        });
        page->setHtml("<title></title>", QUrl(one + "/"));
    }
}

static void forgetSites(const QStringList &names) {
    for (const QNetworkCookie &c : cookies.values())
        if (names.contains(siteOf(c))) normal->cookieStore()->deleteCookie(c);
    for (const QString &name : names) if (!name.isEmpty()) emptySite(name);
    QTimer::singleShot(400, tellSites);
}

static void forget(const QString &what) {
    if (what != "cache") {
        for (const QNetworkCookie &c : cookies.values()) emptySite(siteOf(c));
        normal->cookieStore()->deleteAllCookies();
        normal->clearAllVisitedLinks();
        // The rest cannot be deleted while Chromium has it open: when it starts again.
        QFile mark(place + "/Forget");
        if (!mark.open(QIODevice::WriteOnly)) say("forgotten", 0, { "0" });
    }
    normal->clearHttpCache();
}

static void setOption(const QString &name, const QString &value) {
    bool on = value.toInt() != 0;
    if (name == "filter") { useFilter(value); return; }
    if (name == "allowed") allowed = value.split(' ', Qt::SkipEmptyParts);
    if (name == "autoplay") autoplay = on;
    if (name == "agent") agent = value;

    if (name == "agents") agents = value.split('\n', Qt::SkipEmptyParts);
    for (QWebEngineProfile *p : { normal, hidden }) {
        QWebEngineSettings *s = p->settings();
        if (name == "javascript") s->setAttribute(QWebEngineSettings::JavascriptEnabled, on);
        else if (name == "images") s->setAttribute(QWebEngineSettings::AutoLoadImages, on);
        else if (name == "autoplay") s->setAttribute(QWebEngineSettings::PlaybackRequiresUserGesture, !on);
        else if (name == "fontsize") s->setFontSize(QWebEngineSettings::DefaultFontSize, value.toInt());
        else if (name == "fixedsize") s->setFontSize(QWebEngineSettings::DefaultFixedFontSize, value.toInt());
        else if (name == "font") s->setFontFamily(QWebEngineSettings::StandardFont, value);
        else if (name == "fixedfont") s->setFontFamily(QWebEngineSettings::FixedFont, value);
        else if (name == "cookies") p->cookieStore()->setCookieFilter([value](const QWebEngineCookieStore::FilterRequest &r) {
            return value == "all" || (value != "none" && !r.thirdParty);
        });
    }
    if (QStringList{ "allowed", "autoplay", "agent", "agents" }.contains(name))
        refresh();
}

static void obey(const QStringList &part) {
    if (part.size() < 2) return;
    const QString order = part[0], value = part.value(2);
    int number = part[1].toInt();
    if (order == "option") { setOption(value, part.value(3)); return; }
    if (order == "answer") { if (auto f = waiting.take(number)) f(part.mid(3)); return; }
    if (order == "store" || order == "cancel") {
        QWebEngineDownloadRequest *d = downloads.value(number);
        if (!d) return;
        if (order == "cancel" || value.isEmpty()) { d->cancel(); return; }
        QFileInfo where(value);
        d->setDownloadDirectory(where.path());
        d->setDownloadFileName(where.fileName());
        d->accept();
        d->resume();
        return;
    }
    if (order == "sites") { tellSites(); return; }
    if (order == "forgetsites") { forgetSites(value.split('\n')); return; }
    if (order == "forget") { forget(value); return; }
    if (order == "new" && number < FirstOwn) { pages[number] = new Page(number, value == "private"); return; }
    Page *page = pages.value(number);
    if (!page) return;
    if (order == "attach") page->attach(value.toULong(nullptr, 0));
    else if (order == "load") {
        if (isReading) later << part;
        else {
            page->prepare(QUrl(value));
            page->load(QUrl(value));
        }
    }
    else if (order == "back") page->triggerAction(QWebEnginePage::Back);
    else if (order == "forward") page->triggerAction(QWebEnginePage::Forward);
    else if (order == "reload") page->triggerAction(QWebEnginePage::Reload);
    else if (order == "refetch") page->triggerAction(QWebEnginePage::ReloadAndBypassCache);
    else if (order == "stop") page->triggerAction(QWebEnginePage::Stop);
    else if (order == "zoom") page->setZoomFactor(value.toDouble());
    else if (order == "mute") page->setAudioMuted(value.toInt());
    else if (order == "edit") {
        static const QHash<QString, QWebEnginePage::WebAction> all = { { "Copy", QWebEnginePage::Copy },
            { "Cut", QWebEnginePage::Cut }, { "Paste", QWebEnginePage::Paste }, { "Undo", QWebEnginePage::Undo },
            { "Redo", QWebEnginePage::Redo }, { "SelectAll", QWebEnginePage::SelectAll } };
        if (all.contains(value)) page->triggerAction(all[value]);
    } else if (order == "find") {
        QWebEnginePage::FindFlags how;
        if (!part.value(3).toInt()) how |= QWebEnginePage::FindCaseSensitively;
        if (part.value(4).toInt()) how |= QWebEnginePage::FindBackward;
        page->findText(value, how);
    } else if (order == "unfind") page->findText(QString());
    else if (order == "source") page->toHtml([number, value](const QString &html) {
        QFile file(value);
        bool good = file.open(QIODevice::WriteOnly) && file.write(html.toUtf8()) >= 0;
        say("source", number, { good ? value : "", good ? "" : file.errorString() });
    });
    else if (order == "print") {
        QPageLayout layout(QPageSize(QSizeF(part.value(3, "595").toDouble(), part.value(4, "842").toDouble()), QPageSize::Point),
            QPageLayout::Portrait, QMarginsF(part.value(5, "36").toDouble(), part.value(7, "36").toDouble(),
                                             part.value(6, "36").toDouble(), part.value(8, "36").toDouble()), QPageLayout::Point);
        page->printToPdf(value, layout);
    } else if (order == "trust") {
        trusted << page->keyOf(QUrl(value));
        page->load(QUrl(value));
    } else if (order == "download") page->download(QUrl(value));
    else if (order == "leavefull") page->triggerAction(QWebEnginePage::ExitFullScreen);
    else if (order == "close") { pages.remove(number); page->deleteLater(); }
}

static QString plain(const QString &s) {
    QString r;
    for (qsizetype i = 0; i < s.size(); i++) {
        if (s[i] != '\\' || i + 1 == s.size()) { r += s[i]; continue; }
        QChar c = s[++i];
        r += c == 'n' ? QChar('\n') : c == 't' ? QChar('\t') : c;
    }
    return r;
}

int main(int argc, char *argv[]) {
    if (argc < 4) return 2;
    out = fcntl(1, F_DUPFD_CLOEXEC, 3);
    int in = fcntl(0, F_DUPFD_CLOEXEC, 3), nothing = open("/dev/null", O_RDONLY);
    dup2(2, 1);
    dup2(nothing, 0);
    close(nothing);
    struct rlimit none = { 0, 0 };
    setrlimit(RLIMIT_CORE, &none);
    qputenv("QT_QPA_PLATFORM", "xcb");
    QString data = QString::fromLocal8Bit(argv[1]), caches = QString::fromLocal8Bit(argv[2]);
    QApplication app(argc, argv);
    app.setQuitOnLastWindowClosed(false);
    Clicks clicks;
    app.installEventFilter(&clicks);

    // Apart from that of the other engine.
    place = data + "/Chromium";
    if (QFile::exists(place + "/Forget")) QDir(place).removeRecursively();
    normal = new QWebEngineProfile("WebBrowser");
    normal->setPersistentStoragePath(place);
    normal->setCachePath(caches + "/Chromium");
    hidden = new QWebEngineProfile;
    QObject::connect(normal->cookieStore(), &QWebEngineCookieStore::cookieAdded, [](const QNetworkCookie &c) { cookies[keyOf(c)] = c; });
    QObject::connect(normal->cookieStore(), &QWebEngineCookieStore::cookieRemoved, [](const QNetworkCookie &c) { cookies.remove(keyOf(c)); });
    normal->cookieStore()->loadAllCookies();
    QObject::connect(normal, &QWebEngineProfile::clearHttpCacheCompleted, [] { say("forgotten", 0, { "1" }); });
    for (QWebEngineProfile *p : { normal, hidden }) {
        p->settings()->setAttribute(QWebEngineSettings::FullScreenSupportEnabled, true);
        p->settings()->setAttribute(QWebEngineSettings::PlaybackRequiresUserGesture, true);
        // Only when the person clicks.
        p->settings()->setAttribute(QWebEngineSettings::JavascriptCanOpenWindows, false);
        p->setUrlRequestInterceptor(new Interceptor);
        QObject::connect(p, &QWebEngineProfile::downloadRequested, started);
    }
    QByteArray pending;
    QSocketNotifier news(in, QSocketNotifier::Read);
    QObject::connect(&news, &QSocketNotifier::activated, [&] {
        char bytes[4096];
        ssize_t n = read(in, bytes, sizeof bytes);
        if (n < 0 && (errno == EINTR || errno == EAGAIN)) return;
        // The browser is gone. quit() would ask the windows, and they may refuse.
        if (n <= 0) { news.setEnabled(false); alarm(5); app.exit(0); return; }
        pending.append(bytes, n);
        for (qsizetype end; (end = pending.indexOf('\n')) >= 0;) {
            QStringList part = QString::fromUtf8(pending.first(end)).split('\t');
            pending.remove(0, end + 1);
            for (QString &p : part) p = plain(p);
            obey(part);
        }
    });
    say("ready", 0, { "media" });
    app.exec();
    qDeleteAll(pages);
    // The profiles end after the pages; nothing else is left to do.
    delete normal;
    for (const QString &name : QDir(place + "/IndexedDB").entryList({ "http*_*" }, QDir::Dirs))
        if (isInside(name.section('_', 1, 1), emptied)) QDir(place + "/IndexedDB/" + name).removeRecursively();
    delete hidden;
    return 0;
}
