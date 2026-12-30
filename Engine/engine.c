/*
   Project: WebBrowser
   Module:  engine

   Copyright (C) 2026 Andres Morales

   SPDX-License-Identifier: BSD-2-Clause
*/

/*
   The pages, made by WebKitGTK in a process of their own: GTK and AppKit
   cannot share one, and a page that fails does not take the browser with it.

   Each page is a GtkPlug inside a window of the browser. Orders come by the
   standard input and news go by the standard output, one for each line, its
   parts separated by tabs. The second part is always the number of the page:
   the browser gives those of its pages, and the engine, from FIRST_OWN on,
   those that other pages open.

   Arguments: directory for the data, directory for the cache, version.
*/

#define _GNU_SOURCE
#include <gtk/gtk.h>
#include <gtk/gtkx.h>
#include <sys/resource.h>
#include <glib-unix.h>
#include <webkit2/webkit2.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define FIRST_OWN 1000000

typedef struct {
    int number;
    gboolean private;
    WebKitWebView *view;
    GtkWidget *plug;
    // The certificate that was refused, until the person decides.
    GTlsCertificate *certificate;
    // Its own, because advertisements are shown in some sites.
    WebKitUserContentManager *contents;
    gboolean filtered;
    // How it was asked for, to ask again when the site wants another identity.
    gboolean posted, travelled, starting;
    int changes;
} Page;

static WebKitWebContext *normal, *hidden;
static WebKitSettings *settings;
static gboolean autoplay;
static WebKitUserContentFilterStore *filters;
static WebKitUserContentFilter *filter;
// The sites where advertisements are shown, separated by spaces.
static char **allowed;
// Lines with a site and how to be identified in it; and the settings for each identity.
static char **agents, *agent;
static GHashTable *identities;
static GHashTable *pages, *waiting;
static int nextPage = FIRST_OWN, nextWaiting = 1, out = 1;

// MARK: - News

static void say(const char *what, int number, ...) G_GNUC_NULL_TERMINATED;
static void say(const char *what, int number, ...) {
    GString *line = g_string_new(what);
    g_string_append_printf(line, "\t%d", number);
    va_list list;
    va_start(list, number);
    for (const char *part; (part = va_arg(list, const char *));) {
        g_string_append_c(line, '\t');
        // A tab or a new line inside a part would break the line.
        for (const char *c = part; *c; c++) {
            if (*c == '\\') g_string_append(line, "\\\\");
            else if (*c == '\n') g_string_append(line, "\\n");
            else if (*c == '\t') g_string_append(line, "\\t");
            else g_string_append_c(line, *c);
        }
    }
    va_end(list);
    g_string_append_c(line, '\n');
    for (gsize done = 0; done < line->len;) {
        ssize_t n = write(out, line->str + done, line->len - done);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        done += n;
    }
    g_string_free(line, TRUE);
}

static const char *text(const char *string) { return string ? string : ""; }

// Something that waits for the answer of the person.
static char *wait_for(gpointer object, char *number, gsize size) {
    int key = nextWaiting++;
    g_hash_table_insert(waiting, GINT_TO_POINTER(key), object);
    g_snprintf(number, size, "%d", key);
    return number;
}

static gpointer take_waiting(const char *number) {
    gpointer object = NULL;
    g_hash_table_steal_extended(waiting, GINT_TO_POINTER(atoi(number)), NULL, &object);
    return object;
}

// MARK: - A page

static void changed_title(WebKitWebView *view, GParamSpec *spec, Page *page) {
    say("title", page->number, text(webkit_web_view_get_title(view)), NULL);
}

static gboolean ask_again(Page *page);

static void changed_address(WebKitWebView *view, GParamSpec *spec, Page *page) {
    say("address", page->number, text(webkit_web_view_get_uri(view)), NULL);
    // When it starts it is still that of the page before: it is known here.
    if (page->starting) ask_again(page);
}

static void changed_progress(WebKitWebView *view, GParamSpec *spec, Page *page) {
    char number[16];
    g_ascii_formatd(number, sizeof number, "%.3f", webkit_web_view_get_estimated_load_progress(view));
    say("progress", page->number, number, NULL);
}

static void tell_history(Page *page) {
    say("history", page->number, webkit_web_view_can_go_back(page->view) ? "1" : "0",
        webkit_web_view_can_go_forward(page->view) ? "1" : "0", NULL);
}

static void changed_history(WebKitBackForwardList *list, WebKitBackForwardListItem *added, gpointer removed, Page *page) {
    tell_history(page);
}

// MARK: - Advertisements

// The site or one inside it: www.example.com is of example.com, myexample.com is not.
static gboolean is_inside(const char *host, const char *site, gsize one) {
    gsize all = strlen(host);
    return one && all >= one && !g_ascii_strncasecmp(host + all - one, site, one) && (all == one || host[all - one - 1] == '.');
}

static char *host_of(const char *address) {
    GUri *uri = address ? g_uri_parse(address, G_URI_FLAGS_NON_DNS, NULL) : NULL;
    char *host = uri ? g_strdup(g_uri_get_host(uri)) : NULL;
    if (uri) g_uri_unref(uri);
    return host;
}

static gboolean is_allowed(const char *address) {
    char *host = host_of(address);
    gboolean yes = FALSE;
    for (char **site = allowed; host && site && *site && !yes; site++) yes = is_inside(host, *site, strlen(*site));
    g_free(host);
    return yes;
}

// MARK: - Identity

// Those that are not as they were at first, but the identity.
static void copy_settings(WebKitSettings *from, WebKitSettings *to) {
    guint count;
    GParamSpec **all = g_object_class_list_properties(G_OBJECT_GET_CLASS(from), &count);
    for (guint i = 0; i < count; i++) {
        if ((all[i]->flags & G_PARAM_READWRITE) != G_PARAM_READWRITE || !strcmp(all[i]->name, "user-agent")
            || !strcmp(all[i]->name, "load-icons-ignoring-image-load-setting")) continue;
        GValue one = G_VALUE_INIT, other = G_VALUE_INIT;
        g_object_get_property(G_OBJECT(from), all[i]->name, (g_value_init(&one, all[i]->value_type), &one));
        g_object_get_property(G_OBJECT(to), all[i]->name, (g_value_init(&other, all[i]->value_type), &other));
        if (g_param_values_cmp(all[i], &one, &other)) g_object_set_property(G_OBJECT(to), all[i]->name, &one);
        g_value_unset(&one);
        g_value_unset(&other);
    }
    g_free(all);
}

static WebKitSettings *settings_for(const char *address) {
    char *host = host_of(address);
    const char *name = agent;
    gsize longest = 0;
    for (char **line = agents; host && line && *line; line++) {
        const char *space = strchr(*line, ' ');
        gsize one = space ? space - *line : 0;
        if (one <= longest || !is_inside(host, *line, one)) continue;
        longest = one;
        name = space + 1;
    }
    g_free(host);
    if (!name || !*name) return settings;
    WebKitSettings *own = g_hash_table_lookup(identities, name);
    if (!own) {
        own = webkit_settings_new();
        copy_settings(settings, own);
        webkit_settings_set_user_agent(own, name);
        g_hash_table_insert(identities, g_strdup(name), own);
    }
    return own;
}

// Whether it was another one.
static gboolean identify(Page *page, const char *address) {
    if (!address || g_ascii_strncasecmp(address, "http", 4)) return FALSE;
    WebKitSettings *wanted = settings_for(address);
    if (webkit_web_view_get_settings(page->view) == wanted) return FALSE;
    webkit_web_view_set_settings(page->view, wanted);
    return TRUE;
}

// A link or another page led to a site with another identity: what was asked for had the
// one before, and it is asked for again. Not what sends a form, that would be sent twice.
static gboolean ask_again(Page *page) {
    char *address = g_strdup(webkit_web_view_get_uri(page->view));
    // To load it would forget the pages that come after: it is done when it is here.
    gboolean again = (!page->starting || !page->travelled) && identify(page, address) && !page->posted && ++page->changes < 5;
    if (again && page->starting) webkit_web_view_load_uri(page->view, address);
    else if (again) webkit_web_view_reload(page->view);
    g_free(address);
    return again;
}

// MARK: - Filter

static void filter_page(Page *page) {
    gboolean wanted = filter && !is_allowed(webkit_web_view_get_uri(page->view));
    if (wanted == page->filtered) return;
    page->filtered = wanted;
    if (wanted) webkit_user_content_manager_add_filter(page->contents, filter);
    else webkit_user_content_manager_remove_all_filters(page->contents);
}

static void filter_pages(void) {
    GHashTableIter all;
    gpointer page;
    g_hash_table_iter_init(&all, pages);
    while (g_hash_table_iter_next(&all, NULL, &page)) filter_page(page);
}

static void set_filter(WebKitUserContentFilter *made) {
    GHashTableIter all;
    gpointer one;
    WebKitUserContentFilter *last = filter;
    filter = NULL;
    filter_pages();
    if (last) webkit_user_content_filter_unref(last);
    filter = made;
    g_hash_table_iter_init(&all, pages);
    while (g_hash_table_iter_next(&all, NULL, &one)) filter_page(one);
}

// The last list asked for: what arrives late of another one is not used.
static char *wantedFilter;

static void removed_filter(GObject *store, GAsyncResult *result, gpointer data) {
    webkit_user_content_filter_store_remove_finish(filters, result, NULL);
}

static void old_filters(GObject *store, GAsyncResult *result, gpointer data) {
    char **names = webkit_user_content_filter_store_fetch_identifiers_finish(filters, result);
    for (char **name = names; name && *name; name++)
        if (g_strcmp0(*name, wantedFilter)) webkit_user_content_filter_store_remove(filters, *name, NULL, removed_filter, NULL);
    g_strfreev(names);
}

static void made_filter(GObject *store, GAsyncResult *result, gpointer name) {
    GError *error = NULL;
    WebKitUserContentFilter *made = webkit_user_content_filter_store_save_finish(filters, result, &error);
    gboolean late = g_strcmp0(name, wantedFilter) != 0;
    if (made && !late) {
        set_filter(made);
        webkit_user_content_filter_store_fetch_identifiers(filters, NULL, old_filters, NULL);
    } else if (made) webkit_user_content_filter_unref(made);
    if (!late) say("filter", 0, error ? error->message : "", NULL);
    g_clear_error(&error);
    g_free(name);
}

static void kept_filter(GObject *store, GAsyncResult *result, gpointer path) {
    WebKitUserContentFilter *kept = webkit_user_content_filter_store_load_finish(filters, result, NULL);
    char *name = g_path_get_basename(path);
    if (g_strcmp0(name, wantedFilter)) {
        if (kept) webkit_user_content_filter_unref(kept);
    } else if (kept) {
        set_filter(kept);
        say("filter", 0, "", NULL);
    } else {
        // It takes some seconds with a long list: only the first time.
        GFile *file = g_file_new_for_path(path);
        webkit_user_content_filter_store_save_from_file(filters, name, file, NULL, made_filter, g_strdup(name));
        g_object_unref(file);
    }
    g_free(name);
    g_free(path);
}

// The name of the file changes when what is in it does.
static void use_filter(const char *path) {
    g_free(wantedFilter);
    wantedFilter = *path ? g_path_get_basename(path) : NULL;
    if (!*path) { set_filter(NULL); return; }
    webkit_user_content_filter_store_load(filters, wantedFilter, NULL, kept_filter, g_strdup(path));
}

static void changed_load(WebKitWebView *view, WebKitLoadEvent event, Page *page) {
    page->starting = event == WEBKIT_LOAD_STARTED || event == WEBKIT_LOAD_REDIRECTED;
    if (event == WEBKIT_LOAD_FINISHED) page->changes = 0;
    if (event == WEBKIT_LOAD_COMMITTED && ask_again(page)) return;
    if (event != WEBKIT_LOAD_FINISHED) filter_page(page);
    if (event == WEBKIT_LOAD_STARTED) say("started", page->number, NULL);
    if (event == WEBKIT_LOAD_FINISHED) say("finished", page->number, NULL);
    if (event == WEBKIT_LOAD_COMMITTED) {
        GTlsCertificate *certificate = NULL;
        GTlsCertificateFlags errors = 0;
        gboolean secure = webkit_web_view_get_tls_info(view, &certificate, &errors);
        say("security", page->number, !secure ? "none" : errors ? "bad" : "good", NULL);
        tell_history(page);
    }
}

static void insecure_content(WebKitWebView *view, WebKitInsecureContentEvent event, Page *page) {
    say("security", page->number, "mixed", NULL);
}

// What another window uncovers comes out blank when the page is drawn with OpenGL:
// all of it is drawn again.
static gboolean draw_all(gpointer view) {
    g_object_set_data(G_OBJECT(view), "drawing", NULL);
    gtk_widget_queue_draw(GTK_WIDGET(view));
    return G_SOURCE_REMOVE;
}

static gboolean drawn(GtkWidget *view, cairo_t *cairo, gpointer data) {
    GdkRectangle clip;
    if (gdk_cairo_get_clip_rectangle(cairo, &clip) && !g_object_get_data(G_OBJECT(view), "drawing")
        && (clip.width < gtk_widget_get_allocated_width(view) || clip.height < gtk_widget_get_allocated_height(view))) {
        g_object_set_data(G_OBJECT(view), "drawing", view);
        g_idle_add_full(G_PRIORITY_LOW, draw_all, g_object_ref(view), g_object_unref);
    }
    return FALSE;
}

// The page stays where it was: its address, not that of the file.
static gboolean tell_address(gpointer number) {
    Page *page = g_hash_table_lookup(pages, number);
    if (page) say("address", page->number, text(webkit_web_view_get_uri(page->view)), NULL);
    return G_SOURCE_REMOVE;
}

static gboolean failed_load(WebKitWebView *view, WebKitLoadEvent event, char *address, GError *error, Page *page) {
    // Stopped by the person.
    if (g_error_matches(error, WEBKIT_NETWORK_ERROR, WEBKIT_NETWORK_ERROR_CANCELLED)) return TRUE;
    // It went to a download.
    if (g_error_matches(error, WEBKIT_POLICY_ERROR, WEBKIT_POLICY_ERROR_FRAME_LOAD_INTERRUPTED_BY_POLICY_CHANGE)) {
        g_timeout_add(100, tell_address, GINT_TO_POINTER(page->number));
        return TRUE;
    }
    say("error", page->number, address, error->message, NULL);
    char *where = g_markup_escape_text(address, -1), *why = g_markup_escape_text(error->message, -1);
    char *text = g_strdup_printf("<!DOCTYPE html><meta charset=\"utf-8\"><title>Page Not Available</title><style>"
        "body{background:#fff0d0;color:#000;font:13px Helvetica,Arial,sans-serif;margin:0}"
        "main{max-width:480px;margin:0 auto;padding:64px 24px}"
        "h1{font:italic bold 26px Garamond,Georgia,\"Times New Roman\",serif;color:#402010}"
        "p{line-height:1.45;overflow-wrap:anywhere}</style>"
        "<main><h1>Page Not Available</h1><p><b>%s</b><p>%s", where, why);
    webkit_web_view_load_alternate_html(view, text, address, NULL);
    g_free(text); g_free(why); g_free(where);
    return TRUE;
}

static gboolean failed_certificate(WebKitWebView *view, char *address, GTlsCertificate *certificate,
                                   GTlsCertificateFlags errors, Page *page) {
    const char *why = errors & G_TLS_CERTIFICATE_EXPIRED ? "expired"
        : errors & G_TLS_CERTIFICATE_BAD_IDENTITY ? "identity"
        : errors & G_TLS_CERTIFICATE_REVOKED ? "revoked"
        : errors & G_TLS_CERTIFICATE_UNKNOWN_CA ? "unknown" : "other";
    g_set_object(&page->certificate, certificate);
    say("certificate", page->number, address, why, NULL);
    return TRUE;
}

static void ended_process(WebKitWebView *view, WebKitWebProcessTerminationReason reason, Page *page) {
    say("crashed", page->number, reason == WEBKIT_WEB_PROCESS_EXCEEDED_MEMORY_LIMIT ? "memory" : "failure", NULL);
}

static void under_mouse(WebKitWebView *view, WebKitHitTestResult *hit, guint modifiers, Page *page) {
    say("link", page->number, webkit_hit_test_result_context_is_link(hit)
        ? text(webkit_hit_test_result_get_link_uri(hit)) : "", NULL);
}

static gboolean pressed(GtkWidget *widget, GdkEvent *event, Page *page) {
    say("focus", page->number, NULL);
    return FALSE;
}

// Of a page: with "without sound", that is what WebKit does at first, some sites
// believe that all of them can start, and wait for ever.
static gboolean go_on(WebKitPolicyDecision *decision) {
    WebKitWebsitePolicies *policies = webkit_website_policies_new_with_policies(
        "autoplay", autoplay ? WEBKIT_AUTOPLAY_ALLOW : WEBKIT_AUTOPLAY_DENY, NULL);
    webkit_policy_decision_use_with_policies(decision, policies);
    g_object_unref(policies);
    return TRUE;
}

static gboolean decide(WebKitWebView *view, WebKitPolicyDecision *decision, WebKitPolicyDecisionType type, Page *page) {
    if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) {
        if (webkit_response_policy_decision_is_mime_type_supported(WEBKIT_RESPONSE_POLICY_DECISION(decision)))
            return FALSE;
        webkit_policy_decision_download(decision);
        return TRUE;
    }
    if (type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION) {
        WebKitNavigationAction *action = webkit_navigation_policy_decision_get_navigation_action(
            WEBKIT_NAVIGATION_POLICY_DECISION(decision));
        page->posted = !g_strcmp0(webkit_uri_request_get_http_method(webkit_navigation_action_get_request(action)), "POST");
        page->travelled = webkit_navigation_action_get_navigation_type(action) == WEBKIT_NAVIGATION_TYPE_BACK_FORWARD;
        if (webkit_navigation_action_get_navigation_type(action) != WEBKIT_NAVIGATION_TYPE_LINK_CLICKED) return go_on(decision);
        // The middle button, or Control, opens it apart.
        if (webkit_navigation_action_get_mouse_button(action) != 2
            && !(webkit_navigation_action_get_modifiers(action) & GDK_CONTROL_MASK)) return go_on(decision);
        say("open", page->number, webkit_uri_request_get_uri(webkit_navigation_action_get_request(action)), NULL);
        webkit_policy_decision_ignore(decision);
        return TRUE;
    }
    return FALSE;
}

static gboolean asked_dialog(WebKitWebView *view, WebKitScriptDialog *dialog, Page *page) {
    static const char *names[] = { "alert", "confirm", "prompt", "leave" };
    WebKitScriptDialogType type = webkit_script_dialog_get_dialog_type(dialog);
    if (type > 3) return FALSE;
    char number[16];
    say("dialog", page->number, wait_for(webkit_script_dialog_ref(dialog), number, sizeof number), names[type],
        text(webkit_script_dialog_get_message(dialog)),
        type == WEBKIT_SCRIPT_DIALOG_PROMPT ? text(webkit_script_dialog_prompt_get_default_text(dialog)) : "", NULL);
    return TRUE;
}

static gboolean asked_files(WebKitWebView *view, WebKitFileChooserRequest *request, Page *page) {
    char number[16];
    say("files", page->number, wait_for(g_object_ref(request), number, sizeof number),
        webkit_file_chooser_request_get_select_multiple(request) ? "1" : "0", NULL);
    return TRUE;
}

static gboolean asked_permission(WebKitWebView *view, WebKitPermissionRequest *request, Page *page) {
    const char *what = NULL;
    if (WEBKIT_IS_GEOLOCATION_PERMISSION_REQUEST(request)) what = "place";
    else if (WEBKIT_IS_USER_MEDIA_PERMISSION_REQUEST(request))
        what = webkit_user_media_permission_is_for_video_device(WEBKIT_USER_MEDIA_PERMISSION_REQUEST(request))
            ? "camera" : "microphone";
    if (!what) return FALSE;
    char number[16];
    say("permission", page->number, wait_for(g_object_ref(request), number, sizeof number), what, NULL);
    return TRUE;
}

static gboolean asked_login(WebKitWebView *view, WebKitAuthenticationRequest *request, Page *page) {
    // The other kinds are of certificates: they are left to WebKit.
    WebKitAuthenticationScheme scheme = webkit_authentication_request_get_scheme(request);
    if (scheme != WEBKIT_AUTHENTICATION_SCHEME_HTTP_BASIC && scheme != WEBKIT_AUTHENTICATION_SCHEME_HTTP_DIGEST
        && scheme != WEBKIT_AUTHENTICATION_SCHEME_DEFAULT) return FALSE;
    char number[16];
    say("login", page->number, wait_for(g_object_ref(request), number, sizeof number),
        text(webkit_authentication_request_get_host(request)), text(webkit_authentication_request_get_realm(request)),
        webkit_authentication_request_is_retry(request) ? "1" : "0", NULL);
    return TRUE;
}

static gboolean entered_full(WebKitWebView *view, Page *page) { say("full", page->number, "1", NULL); return FALSE; }
static gboolean left_full(WebKitWebView *view, Page *page) { say("full", page->number, "0", NULL); return FALSE; }
static void closed(WebKitWebView *view, Page *page) { say("close", page->number, NULL); }

static void found(WebKitFindController *finder, guint count, Page *page) {
    char number[16];
    g_snprintf(number, sizeof number, "%u", count);
    say("found", page->number, number, NULL);
}

static void not_found(WebKitFindController *finder, Page *page) { say("found", page->number, "0", NULL); }

static GtkWidget *asked_page(WebKitWebView *view, WebKitNavigationAction *action, Page *page);

static void free_page(gpointer data) {
    Page *page = data;
    g_signal_handlers_disconnect_by_data(page->view, page);
    g_signal_handlers_disconnect_by_data(webkit_web_view_get_find_controller(page->view), page);
    g_signal_handlers_disconnect_by_data(webkit_web_view_get_back_forward_list(page->view), page);
    webkit_web_view_try_close(page->view);
    if (page->plug) gtk_widget_destroy(page->plug);
    g_object_unref(page->view);
    g_object_unref(page->contents);
    g_clear_object(&page->certificate);
    g_free(page);
}

// X gives the keys to the window under the mouse, whoever has the focus: the page would take those
// of the menus and those of the address. The browser gives them to it when they are its own.
static void leave_keys(GdkWindow *window) {
    if (!window) return;
    gdk_window_set_events(window, gdk_window_get_events(window) & ~(GDK_KEY_PRESS_MASK | GDK_KEY_RELEASE_MASK));
    GList *children = gdk_window_get_children(window);
    for (GList *l = children; l; l = l->next) leave_keys(l->data);
    g_list_free(children);
}

static Page *make_page(int number, gboolean private, WebKitWebView *from) {
    Page *page = g_new0(Page, 1);
    page->number = number;
    page->private = private;
    page->contents = webkit_user_content_manager_new();
    page->view = from ? g_object_new(WEBKIT_TYPE_WEB_VIEW, "related-view", from,
                                     "settings", webkit_web_view_get_settings(from),
                                     "user-content-manager", page->contents, NULL)
        : g_object_new(WEBKIT_TYPE_WEB_VIEW, "web-context", private ? hidden : normal, "settings", settings,
                       "user-content-manager", page->contents, NULL);
    g_object_ref_sink(page->view);
    WebKitWebView *view = page->view;
    g_signal_connect(view, "notify::title", G_CALLBACK(changed_title), page);
    g_signal_connect(view, "notify::uri", G_CALLBACK(changed_address), page);
    g_signal_connect(view, "notify::estimated-load-progress", G_CALLBACK(changed_progress), page);
    g_signal_connect(view, "load-changed", G_CALLBACK(changed_load), page);
    g_signal_connect(view, "draw", G_CALLBACK(drawn), NULL);
    g_signal_connect(view, "load-failed", G_CALLBACK(failed_load), page);
    g_signal_connect(view, "load-failed-with-tls-errors", G_CALLBACK(failed_certificate), page);
    g_signal_connect(view, "insecure-content-detected", G_CALLBACK(insecure_content), page);
    g_signal_connect(view, "web-process-terminated", G_CALLBACK(ended_process), page);
    g_signal_connect(view, "mouse-target-changed", G_CALLBACK(under_mouse), page);
    g_signal_connect(view, "button-press-event", G_CALLBACK(pressed), page);
    g_signal_connect(view, "decide-policy", G_CALLBACK(decide), page);
    g_signal_connect(view, "script-dialog", G_CALLBACK(asked_dialog), page);
    g_signal_connect(view, "run-file-chooser", G_CALLBACK(asked_files), page);
    g_signal_connect(view, "permission-request", G_CALLBACK(asked_permission), page);
    g_signal_connect(view, "authenticate", G_CALLBACK(asked_login), page);
    g_signal_connect(view, "enter-fullscreen", G_CALLBACK(entered_full), page);
    g_signal_connect(view, "leave-fullscreen", G_CALLBACK(left_full), page);
    g_signal_connect(view, "create", G_CALLBACK(asked_page), page);
    g_signal_connect(view, "close", G_CALLBACK(closed), page);
    g_signal_connect(webkit_web_view_get_back_forward_list(view), "changed", G_CALLBACK(changed_history), page);
    WebKitFindController *finder = webkit_web_view_get_find_controller(view);
    g_signal_connect(finder, "found-text", G_CALLBACK(found), page);
    g_signal_connect(finder, "failed-to-find-text", G_CALLBACK(not_found), page);
    g_hash_table_insert(pages, GINT_TO_POINTER(number), page);
    filter_page(page);
    return page;
}

// A page opens another one: it keeps its relation with it, as sign-in windows need.
static GtkWidget *asked_page(WebKitWebView *view, WebKitNavigationAction *action, Page *page) {
    Page *made = make_page(nextPage++, page->private, view);
    char number[16];
    g_snprintf(number, sizeof number, "%d", made->number);
    say("made", page->number, number, NULL);
    return GTK_WIDGET(made->view);
}

// MARK: - Downloads

// Those of the downloads are not numbers of pages: they go apart.
static char *download_id(gpointer number, char *id) {
    g_snprintf(id, 16, "%d", GPOINTER_TO_INT(number));
    return id;
}

static void received(WebKitDownload *download, guint64 length, gpointer number) {
    // Not for every piece that comes.
    gint64 now = g_get_monotonic_time(), last = GPOINTER_TO_SIZE(g_object_get_data(G_OBJECT(download), "told"));
    if (now - last < 200000) return;
    g_object_set_data(G_OBJECT(download), "told", GSIZE_TO_POINTER((gsize)now));
    char id[16], done[32], total[32];
    WebKitURIResponse *response = webkit_download_get_response(download);
    g_snprintf(done, sizeof done, "%" G_GUINT64_FORMAT, webkit_download_get_received_data_length(download));
    g_snprintf(total, sizeof total, "%" G_GUINT64_FORMAT, response ? webkit_uri_response_get_content_length(response) : 0);
    say("received", 0, download_id(number, id), done, total, NULL);
}

static gboolean named_download(WebKitDownload *download, char *name, gpointer number) {
    char id[16];
    say("download", 0, download_id(number, id), text(webkit_uri_request_get_uri(webkit_download_get_request(download))),
        text(name), NULL);
    return TRUE;
}

static void failed_download(WebKitDownload *download, GError *error, gpointer number) {
    g_object_set_data(G_OBJECT(download), "failed", GINT_TO_POINTER(1));
    char id[16];
    say("undone", 0, download_id(number, id), g_error_matches(error, WEBKIT_DOWNLOAD_ERROR,
        WEBKIT_DOWNLOAD_ERROR_CANCELLED_BY_USER) ? "" : error->message, NULL);
}

static void finished_download(WebKitDownload *download, gpointer number) {
    if (!g_object_get_data(G_OBJECT(download), "failed")) {
        char id[16], length[32];
        g_snprintf(length, sizeof length, "%" G_GUINT64_FORMAT, webkit_download_get_received_data_length(download));
        say("done", 0, download_id(number, id), length, NULL);
    }
    g_object_unref(download);
    g_hash_table_steal(waiting, number);
}

static void started_download(WebKitWebContext *context, WebKitDownload *download, gpointer data) {
    gpointer number = GINT_TO_POINTER(nextWaiting++);
    g_hash_table_insert(waiting, number, g_object_ref(download));
    g_signal_connect(download, "decide-destination", G_CALLBACK(named_download), number);
    g_signal_connect(download, "received-data", G_CALLBACK(received), number);
    g_signal_connect(download, "failed", G_CALLBACK(failed_download), number);
    g_signal_connect(download, "finished", G_CALLBACK(finished_download), number);
}

// MARK: - Orders

typedef struct { int number; char *path; } Source;

static void got_source(GObject *resource, GAsyncResult *result, gpointer data) {
    Source *source = data;
    gsize length = 0;
    GError *error = NULL;
    guchar *bytes = webkit_web_resource_get_data_finish(WEBKIT_WEB_RESOURCE(resource), result, &length, &error);
    if (bytes && g_file_set_contents(source->path, (char *)bytes, length, &error))
        say("source", source->number, source->path, "", NULL);
    else say("source", source->number, "", error ? error->message : "", NULL);
    g_clear_error(&error);
    g_free(bytes);
    g_free(source->path);
    g_free(source);
}

// The sites that keep something here.
static void got_sites(GObject *manager, GAsyncResult *result, gpointer data) {
    GList *all = webkit_website_data_manager_fetch_finish(WEBKIT_WEBSITE_DATA_MANAGER(manager), result, NULL);
    GString *names = g_string_new(NULL);
    for (GList *l = all; l; l = l->next) {
        const char *name = webkit_website_data_get_name(l->data);
        // Those without cookies nor anything that the page kept have only its cache.
        if (webkit_website_data_get_types(l->data) & ~(WEBKIT_WEBSITE_DATA_MEMORY_CACHE | WEBKIT_WEBSITE_DATA_DISK_CACHE
            | WEBKIT_WEBSITE_DATA_HSTS_CACHE)) g_string_append_printf(names, "%s%s", names->len ? "\n" : "", name);
    }
    say("sites", 0, names->str, NULL);
    g_string_free(names, TRUE);
    g_list_free_full(all, (GDestroyNotify)webkit_website_data_unref);
}

static void tell_sites(void) {
    webkit_website_data_manager_fetch(webkit_web_context_get_website_data_manager(normal), WEBKIT_WEBSITE_DATA_ALL,
                                      NULL, got_sites, NULL);
}

static void removed_sites(GObject *manager, GAsyncResult *result, gpointer data) {
    webkit_website_data_manager_remove_finish(WEBKIT_WEBSITE_DATA_MANAGER(manager), result, NULL);
    tell_sites();
}

static void remove_sites(GObject *manager, GAsyncResult *result, gpointer names) {
    GList *all = webkit_website_data_manager_fetch_finish(WEBKIT_WEBSITE_DATA_MANAGER(manager), result, NULL), *these = NULL;
    for (GList *l = all; l; l = l->next)
        if (g_strv_contains(names, webkit_website_data_get_name(l->data))) these = g_list_prepend(these, l->data);
    if (these) webkit_website_data_manager_remove(WEBKIT_WEBSITE_DATA_MANAGER(manager), WEBKIT_WEBSITE_DATA_ALL, these,
                                                  NULL, removed_sites, NULL);
    else tell_sites();
    g_list_free(these);
    g_list_free_full(all, (GDestroyNotify)webkit_website_data_unref);
    g_strfreev(names);
}

static void forgotten(GObject *manager, GAsyncResult *result, gpointer data) {
    say("forgotten", 0, webkit_website_data_manager_clear_finish(WEBKIT_WEBSITE_DATA_MANAGER(manager), result, NULL)
        ? "1" : "0", NULL);
}

static void printed(WebKitPrintOperation *operation, char *path) {
    int number = GPOINTER_TO_INT(g_object_get_data(G_OBJECT(operation), "page"));
    if (!g_object_get_data(G_OBJECT(operation), "failed")) say("printed", number, path, "", NULL);
    g_object_unref(operation);
}

static void not_printed(WebKitPrintOperation *operation, GError *error, char *path) {
    g_object_set_data(G_OBJECT(operation), "failed", GINT_TO_POINTER(1));
    say("printed", GPOINTER_TO_INT(g_object_get_data(G_OBJECT(operation), "page")), "", error->message, NULL);
}

static void free_text(gpointer string, GClosure *closure) { g_free(string); }

// The browser sends it to the printer: here it is only drawn. Sizes in points.
static void print_page(Page *page, const char *path, char **part, guint count) {
    double v[6] = { 595, 842, 36, 36, 36, 36 };
    for (guint i = 0; i < 6 && i < count; i++) v[i] = g_ascii_strtod(part[i], NULL);
    WebKitPrintOperation *operation = webkit_print_operation_new(page->view);
    GtkPrintSettings *print = gtk_print_settings_new();
    char *address = g_filename_to_uri(path, NULL, NULL);
    gtk_print_settings_set(print, GTK_PRINT_SETTINGS_OUTPUT_URI, address);
    gtk_print_settings_set(print, GTK_PRINT_SETTINGS_OUTPUT_FILE_FORMAT, "pdf");
    gtk_print_settings_set_printer(print, "Print to File");
    GtkPageSetup *setup = gtk_page_setup_new();
    GtkPaperSize *paper = gtk_paper_size_new_custom("page", "Page", v[0], v[1], GTK_UNIT_POINTS);
    gtk_page_setup_set_paper_size(setup, paper);
    gtk_page_setup_set_left_margin(setup, v[2], GTK_UNIT_POINTS);
    gtk_page_setup_set_right_margin(setup, v[3], GTK_UNIT_POINTS);
    gtk_page_setup_set_top_margin(setup, v[4], GTK_UNIT_POINTS);
    gtk_page_setup_set_bottom_margin(setup, v[5], GTK_UNIT_POINTS);
    webkit_print_operation_set_print_settings(operation, print);
    webkit_print_operation_set_page_setup(operation, setup);
    g_object_set_data(G_OBJECT(operation), "page", GINT_TO_POINTER(page->number));
    g_signal_connect_data(operation, "failed", G_CALLBACK(not_printed), g_strdup(path), free_text, 0);
    g_signal_connect_data(operation, "finished", G_CALLBACK(printed), g_strdup(path), free_text, 0);
    webkit_print_operation_print(operation);
    gtk_paper_size_free(paper);
    g_object_unref(setup);
    g_object_unref(print);
    g_free(address);
}

static void set_option(const char *name, const char *value) {
    gboolean on = atoi(value) != 0;
    if (!strcmp(name, "javascript")) webkit_settings_set_enable_javascript(settings, on);
    else if (!strcmp(name, "images")) webkit_settings_set_auto_load_images(settings, on);
    else if (!strcmp(name, "autoplay")) {
        autoplay = on;
        webkit_settings_set_media_playback_requires_user_gesture(settings, !on);
    }
    else if (!strcmp(name, "fontsize")) webkit_settings_set_default_font_size(settings, atoi(value));
    else if (!strcmp(name, "fixedsize")) webkit_settings_set_default_monospace_font_size(settings, atoi(value));
    else if (!strcmp(name, "font")) webkit_settings_set_default_font_family(settings, value);
    else if (!strcmp(name, "fixedfont")) webkit_settings_set_monospace_font_family(settings, value);
    else if (!strcmp(name, "agent")) {
        g_free(agent);
        agent = g_strdup(value);
    } else if (!strcmp(name, "agents")) {
        g_strfreev(agents);
        agents = g_strsplit(value, "\n", -1);
    }
    else if (!strcmp(name, "filter")) use_filter(value);
    else if (!strcmp(name, "allowed")) {
        g_strfreev(allowed);
        allowed = g_strsplit(value, " ", -1);
        filter_pages();
    }
    else if (!strcmp(name, "cookies")) {
        WebKitCookieAcceptPolicy policy = !strcmp(value, "all") ? WEBKIT_COOKIE_POLICY_ACCEPT_ALWAYS
            : !strcmp(value, "none") ? WEBKIT_COOKIE_POLICY_ACCEPT_NEVER : WEBKIT_COOKIE_POLICY_ACCEPT_NO_THIRD_PARTY;
        webkit_cookie_manager_set_accept_policy(webkit_web_context_get_cookie_manager(normal), policy);
        webkit_cookie_manager_set_accept_policy(webkit_web_context_get_cookie_manager(hidden), policy);
    }
    GHashTableIter all;
    gpointer own;
    g_hash_table_iter_init(&all, identities);
    while (g_hash_table_iter_next(&all, NULL, &own)) copy_settings(settings, own);
}

static void answer(char **part, guint count) {
    const char *kind = part[2], *value = count > 3 ? part[3] : "", *more = count > 4 ? part[4] : "";
    gpointer object = take_waiting(part[1]);
    if (!object) return;
    gboolean yes = !strcmp(value, "1");
    if (!strcmp(kind, "dialog")) {
        WebKitScriptDialog *dialog = object;
        WebKitScriptDialogType type = webkit_script_dialog_get_dialog_type(dialog);
        if (type == WEBKIT_SCRIPT_DIALOG_CONFIRM || type == WEBKIT_SCRIPT_DIALOG_BEFORE_UNLOAD_CONFIRM)
            webkit_script_dialog_confirm_set_confirmed(dialog, yes);
        if (type == WEBKIT_SCRIPT_DIALOG_PROMPT && yes) webkit_script_dialog_prompt_set_text(dialog, more);
        webkit_script_dialog_close(dialog);
        webkit_script_dialog_unref(dialog);
    } else if (!strcmp(kind, "files")) {
        // The rest of the parts are paths: none is to cancel.
        if (count > 3 && *value) webkit_file_chooser_request_select_files(object, (const char *const *)&part[3]);
        else webkit_file_chooser_request_cancel(object);
        g_object_unref(object);
    } else if (!strcmp(kind, "login")) {
        // Without a name it is cancelled. It is not kept when the browser ends.
        if (count > 4) {
            WebKitCredential *who = webkit_credential_new(value, more, WEBKIT_CREDENTIAL_PERSISTENCE_FOR_SESSION);
            webkit_authentication_request_authenticate(object, who);
            webkit_credential_free(who);
        } else webkit_authentication_request_cancel(object);
        g_object_unref(object);
    } else if (!strcmp(kind, "permission")) {
        if (yes) webkit_permission_request_allow(object);
        else webkit_permission_request_deny(object);
        g_object_unref(object);
    }
}

static void order_download(const char *order, char **part, guint count) {
    WebKitDownload *download = g_hash_table_lookup(waiting, GINT_TO_POINTER(atoi(part[1])));
    if (!download || !WEBKIT_IS_DOWNLOAD(download)) return;
    if (!strcmp(order, "store") && count > 2 && *part[2]) {
        char *address = g_filename_to_uri(part[2], NULL, NULL);
        webkit_download_set_allow_overwrite(download, TRUE);
        webkit_download_set_destination(download, address);
        g_free(address);
    } else webkit_download_cancel(download);
}

static void obey(char **part, guint count) {
    const char *order = part[0], *value = count > 2 ? part[2] : "";
    if (count < 2) return;
    int number = atoi(part[1]);
    if (!strcmp(order, "option") && count > 3) { set_option(part[2], part[3]); return; }
    if (!strcmp(order, "answer") && count > 2) { answer(part, count); return; }
    if (!strcmp(order, "store") || !strcmp(order, "cancel")) { order_download(order, part, count); return; }
    if (!strcmp(order, "sites")) { tell_sites(); return; }
    if (!strcmp(order, "forgetsites")) {
        webkit_website_data_manager_fetch(webkit_web_context_get_website_data_manager(normal), WEBKIT_WEBSITE_DATA_ALL,
                                          NULL, remove_sites, g_strsplit(value, "\n", -1));
        return;
    }
    if (!strcmp(order, "forget")) {
        // The kinds: "cache" or "all"; and the seconds since when, or 0.
        WebKitWebsiteDataTypes types = !strcmp(value, "cache")
            ? WEBKIT_WEBSITE_DATA_MEMORY_CACHE | WEBKIT_WEBSITE_DATA_DISK_CACHE : WEBKIT_WEBSITE_DATA_ALL;
        webkit_website_data_manager_clear(webkit_web_context_get_website_data_manager(normal), types,
                                          (count > 3 ? atoll(part[3]) : 0) * G_TIME_SPAN_SECOND, NULL, forgotten, NULL);
        return;
    }
    if (!strcmp(order, "new") && number < FIRST_OWN) { make_page(number, !strcmp(value, "private"), NULL); return; }
    Page *page = g_hash_table_lookup(pages, GINT_TO_POINTER(number));
    if (!page) return;
    WebKitWebView *view = page->view;
    if (!strcmp(order, "attach") && !page->plug) {
        page->plug = gtk_plug_new(strtoul(value, NULL, 0));
        // GTK starts with 200 x 200, and when it is busy it does not hear of the size that the browser gives it.
        Window root;
        int x, y;
        unsigned width = 0, height = 0, border, depth;
        if (XGetGeometry(gdk_x11_get_default_xdisplay(), strtoul(value, NULL, 0), &root, &x, &y, &width, &height, &border, &depth)
            && width > 1 && height > 1) gtk_window_set_default_size(GTK_WINDOW(page->plug), width, height);
        gtk_container_add(GTK_CONTAINER(page->plug), GTK_WIDGET(view));
        gtk_widget_show_all(page->plug);
        gtk_widget_grab_focus(GTK_WIDGET(view));
        leave_keys(gtk_widget_get_window(page->plug));
        char plug[32];
        g_snprintf(plug, sizeof plug, "%lu", (unsigned long)gtk_plug_get_id(GTK_PLUG(page->plug)));
        say("plug", number, plug, NULL);
    } else if (!strcmp(order, "load")) {
        identify(page, value);
        webkit_web_view_load_uri(view, value);
    }
    else if (!strcmp(order, "back")) webkit_web_view_go_back(view);
    else if (!strcmp(order, "forward")) webkit_web_view_go_forward(view);
    else if (!strcmp(order, "reload") || !strcmp(order, "refetch")) {
        identify(page, webkit_web_view_get_uri(view));
        if (!strcmp(order, "reload")) webkit_web_view_reload(view);
        else webkit_web_view_reload_bypass_cache(view);
    }
    else if (!strcmp(order, "stop")) webkit_web_view_stop_loading(view);
    else if (!strcmp(order, "zoom")) webkit_web_view_set_zoom_level(view, g_ascii_strtod(value, NULL));
    else if (!strcmp(order, "mute")) webkit_web_view_set_is_muted(view, atoi(value) != 0);
    else if (!strcmp(order, "edit")) webkit_web_view_execute_editing_command(view, value);
    else if (!strcmp(order, "find")) {
        guint32 how = WEBKIT_FIND_OPTIONS_WRAP_AROUND;
        if (count > 3 && atoi(part[3])) how |= WEBKIT_FIND_OPTIONS_CASE_INSENSITIVE;
        WebKitFindController *finder = webkit_web_view_get_find_controller(view);
        const char *last = webkit_find_controller_get_search_text(finder);
        gboolean back = count > 4 && atoi(part[4]);
        // The same text again: the next one, or the previous one.
        if (!g_strcmp0(last, value) && (webkit_find_controller_get_options(finder) & ~WEBKIT_FIND_OPTIONS_BACKWARDS) == how) {
            if (back) webkit_find_controller_search_previous(finder);
            else webkit_find_controller_search_next(finder);
        } else webkit_find_controller_search(finder, value, back ? how | WEBKIT_FIND_OPTIONS_BACKWARDS : how, 1000);
    } else if (!strcmp(order, "unfind")) webkit_find_controller_search_finish(webkit_web_view_get_find_controller(view));
    else if (!strcmp(order, "source")) {
        WebKitWebResource *resource = webkit_web_view_get_main_resource(view);
        if (!resource) { say("source", number, "", "", NULL); return; }
        Source *source = g_new0(Source, 1);
        source->number = number;
        source->path = g_strdup(value);
        webkit_web_resource_get_data(resource, NULL, got_source, source);
    } else if (!strcmp(order, "print")) print_page(page, value, &part[3], count > 3 ? count - 3 : 0);
    else if (!strcmp(order, "trust") && page->certificate) {
        GUri *address = g_uri_parse(value, G_URI_FLAGS_NONE, NULL);
        if (!address) return;
        webkit_web_context_allow_tls_certificate_for_host(page->private ? hidden : normal, page->certificate,
                                                          g_uri_get_host(address));
        g_uri_unref(address);
        g_clear_object(&page->certificate);
        webkit_web_view_load_uri(view, value);
    } else if (!strcmp(order, "download")) webkit_web_view_download_uri(view, value);
    else if (!strcmp(order, "leavefull")) webkit_web_view_evaluate_javascript(view,
        "document.exitFullscreen && document.exitFullscreen()", -1, NULL, NULL, NULL, NULL, NULL);
    else if (!strcmp(order, "close")) g_hash_table_remove(pages, GINT_TO_POINTER(number));
}

static void restore(char *string) {
    char *to = string;
    for (char *from = string; *from; from++) {
        if (*from != '\\' || !from[1]) { *to++ = *from; continue; }
        from++;
        *to++ = *from == 'n' ? '\n' : *from == 't' ? '\t' : *from;
    }
    *to = 0;
}

static gboolean orders(gint in, GIOCondition condition, gpointer data) {
    static GString *pending;
    if (!pending) pending = g_string_new(NULL);
    char bytes[4096];
    ssize_t length = read(in, bytes, sizeof bytes);
    if (length < 0 && (errno == EINTR || errno == EAGAIN)) return TRUE;
    // The browser is gone.
    if (length <= 0) { gtk_main_quit(); return FALSE; }
    g_string_append_len(pending, bytes, length);
    for (char *end; (end = memchr(pending->str, '\n', pending->len));) {
        char *line = g_strndup(pending->str, end - pending->str);
        g_string_erase(pending, 0, end - pending->str + 1);
        char **part = g_strsplit(line, "\t", -1);
        for (char **p = part; *p; p++) restore(*p);
        obey(part, g_strv_length(part));
        g_strfreev(part);
        g_free(line);
    }
    return TRUE;
}

// Without them a page with a video or a sound does not say so: it ends.
static gboolean has_media(void) {
    // GStreamer comes with WebKit, but perhaps not what is needed to build with it.
    gpointer (*find)(const char *) = (gpointer (*)(const char *))dlsym(RTLD_DEFAULT, "gst_element_factory_find");
    void (*start)(int *, char ***) = (void (*)(int *, char ***))dlsym(RTLD_DEFAULT, "gst_init");
    if (!find || !start) return FALSE;
    start(NULL, NULL);
    return find("autoaudiosink") && find("appsink") && find("scaletempo");
}

// The window of a page is inside one of the browser, and goes away with it at any time.
static XErrorHandler gdkErrors;
static int x_error(Display *display, XErrorEvent *error) {
    if (error->error_code == BadWindow || error->error_code == BadDrawable) return 0;
    return gdkErrors(display, error);
}

int main(int argc, char *argv[]) {
    if (argc < 4) return 2;
    // Nothing but the news may go out by there, nor may the processes of WebKit keep it open.
    out = fcntl(1, F_DUPFD_CLOEXEC, 3);
    int in = fcntl(0, F_DUPFD_CLOEXEC, 3), nothing = open("/dev/null", O_RDONLY);
    dup2(2, 1);
    dup2(nothing, 0);
    close(nothing);
    // The bridge for accessibility fails inside a window of another program.
    // WebKit sometimes aborts while it quits: its core files take gigabytes.
    setrlimit(RLIMIT_CORE, &(struct rlimit){ 0, 0 });
    g_setenv("NO_AT_BRIDGE", "1", TRUE);
    gdk_set_allowed_backends("x11");
    gtk_init(&argc, &argv);
    gdkErrors = XSetErrorHandler(x_error);

    pages = g_hash_table_new_full(NULL, NULL, NULL, free_page);
    waiting = g_hash_table_new(NULL, NULL);
    WebKitWebsiteDataManager *data = webkit_website_data_manager_new("base-data-directory", argv[1],
                                                                     "base-cache-directory", argv[2], NULL);
    normal = webkit_web_context_new_with_website_data_manager(data);
    hidden = webkit_web_context_new_ephemeral();
    char *cookies = g_build_filename(argv[1], "Cookies.sqlite", NULL), *kept = g_build_filename(argv[2], "Filters", NULL);
    webkit_cookie_manager_set_persistent_storage(webkit_web_context_get_cookie_manager(normal), cookies,
                                                 WEBKIT_COOKIE_PERSISTENT_STORAGE_SQLITE);
    filters = webkit_user_content_filter_store_new(kept);
    g_signal_connect(normal, "download-started", G_CALLBACK(started_download), NULL);
    g_signal_connect(hidden, "download-started", G_CALLBACK(started_download), NULL);
    identities = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_object_unref);
    settings = webkit_settings_new();
    webkit_settings_set_enable_developer_extras(settings, FALSE);
    // Off at first in WebKit; without it the video of some sites never starts.
    webkit_settings_set_enable_media_capabilities(settings, TRUE);
    gboolean media = has_media();
    webkit_settings_set_enable_media(settings, media);
    g_unix_fd_add(in, G_IO_IN | G_IO_HUP, orders, NULL);
    say("ready", 0, media ? "media" : "", NULL);
    gtk_main();
    g_hash_table_remove_all(pages);
    return 0;
}
