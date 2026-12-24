// Python Indent — macOS port of the Windows Notepad++ plugin.
// After Enter in a Python document: if the previous line starts with a clause
// header (if/for/def/class/match…), indent one extra level; otherwise copy the
// previous line's indent characters exactly (only when they differ, to avoid
// fighting the host's own maintain-indent).
//
// Port notes vs. the Windows source (src/PythonIndent/PythonIndent.cpp):
//  * The Windows build sits on the repo's NppUtils helper lib whose ctor
//    unconditionally creates a hidden Scintilla via NPPM_CREATESCINTILLAHANDLE
//    (not implemented here) — the ~190-line plugin is re-expressed directly
//    against the plugin interface instead; the helper lib is NOT ported.
//  * Upstream's `SC_PERFORMED_USER && fire_enter` is constant-true on the
//    left side — the effective behavior (apply on the first SCN_UPDATEUI after
//    the Enter) is kept, which is also the intent: run after Scintilla and the
//    host's own auto-indent finished processing the new line.
//  * Scintilla notifies each EOL char after Enter ('\r','\n' for CRLF), so the
//    '\n' trigger covers LF and CRLF documents exactly as on Windows.
//  * SCI_GETLINE output is staged on the heap, never a fixed stack buffer.
//  * Settings: plugins/Config/Python Indent.ini, same [Settings] Enable key as
//    the Windows build (written on toggle and at NPPN_SHUTDOWN).
// All messages used are old-stock — no 1.1.5-only API, works on 1.1.3+.
#import <Cocoa/Cocoa.h>
#include "Scintilla.h"
#include "NppPluginInterfaceMac.h"
#include <cstring>
#include <string>
#include <vector>

namespace {

constexpr int kLangPython = 22;   // L_PYTHON

NppData g_npp;
FuncItem g_items[1];
bool g_enable = false;            // Windows default: readSetting<bool>("Enable") with def 0
bool g_fire_enter = false;
std::string g_ini_path;           // UTF-8

intptr_t host(uint32_t msg, uintptr_t w, intptr_t l) {
    return g_npp._sendMessage(g_npp._nppHandle, msg, w, l);
}
NppHandle currentSci() {
    int view = 0;
    host(NPPM_GETCURRENTSCINTILLA, 0, (intptr_t)&view);
    return view == 0 ? g_npp._scintillaMainHandle : g_npp._scintillaSecondHandle;
}
intptr_t sci(NppHandle h, uint32_t msg, uintptr_t w = 0, intptr_t l = 0) {
    return g_npp._sendMessage(h, msg, w, l);
}

// Whole line including its EOL chars, heap-staged (SCI_GETLINE writes
// SCI_LINELENGTH bytes with no terminator — never use a fixed stack buffer).
std::string lineText(NppHandle h, intptr_t line) {
    if (line < 0 || line >= sci(h, SCI_GETLINECOUNT)) return "";
    intptr_t len = sci(h, SCI_LINELENGTH, (uintptr_t)line);
    if (len <= 0) return "";
    std::vector<char> buf((size_t)len + 1, '\0');
    sci(h, SCI_GETLINE, (uintptr_t)line, (intptr_t)buf.data());
    return std::string(buf.data(), (size_t)len);
}
// The exact indent characters of a line (upstream getLineIndent semantics:
// negative line → "", past-the-end → last line's).
std::string lineIndentChars(NppHandle h, intptr_t line) {
    if (line < 0) return "";
    intptr_t count = sci(h, SCI_GETLINECOUNT);
    if (line >= count) line = count - 1;
    std::string text = lineText(h, line);
    size_t i = 0;
    while (i < text.size() && (text[i] == ' ' || text[i] == '\t')) i++;
    return text.substr(0, i);
}
// Line content past the indent, without the EOL (upstream getLineWithoutIndent).
std::string lineWithoutIndent(NppHandle h, intptr_t line) {
    std::string text = lineText(h, line);
    size_t i = 0;
    while (i < text.size() && (text[i] == ' ' || text[i] == '\t')) i++;
    size_t end = text.size();
    while (end > i && (text[end - 1] == '\n' || text[end - 1] == '\r')) end--;
    return text.substr(i, end - i);
}

bool isVarName(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') || c == '_';
}

bool shouldIndent(NppHandle h, intptr_t lineNumber) {
    static const char *kClauseHeaders[] = {
        "if", "elif", "else",
        "for", "async for", "while",
        "try", "except", "finally",
        "with", "async with",
        "def", "async def", "class",
        "match", "case",
    };
    const std::string line = lineWithoutIndent(h, lineNumber);
    for (const char *header : kClauseHeaders) {
        size_t n = strlen(header);
        if (line.compare(0, n, header) == 0 && !isVarName(line.c_str()[n]))
            return true;
    }
    return false;
}

void pythonAutoIndent() {
    if (!g_enable) return;
    int lang = -1;
    host(NPPM_GETCURRENTLANGTYPE, 0, (intptr_t)&lang);
    if (lang != kLangPython) return;

    NppHandle h = currentSci();
    intptr_t line = sci(h, SCI_LINEFROMPOSITION, (uintptr_t)sci(h, SCI_GETCURRENTPOS));
    if (line <= 0) return;

    sci(h, SCI_BEGINUNDOACTION);
    intptr_t previousIndent = sci(h, SCI_GETLINEINDENTATION, (uintptr_t)(line - 1));
    if (shouldIndent(h, line - 1)) {
        intptr_t tabSize = sci(h, SCI_GETTABWIDTH);
        sci(h, SCI_SETLINEINDENTATION, (uintptr_t)line, previousIndent + tabSize);
        intptr_t pos = sci(h, SCI_GETLINEINDENTPOSITION, (uintptr_t)line);
        sci(h, SCI_GOTOPOS, (uintptr_t)pos);
        sci(h, SCI_CHOOSECARETX);
    } else {
        // Copy the previous indent CHARACTERS exactly, and only when they
        // differ (upstream: avoids conflicts with other plugins / host indent).
        std::string prev = lineIndentChars(h, line - 1);
        std::string cur = lineIndentChars(h, line);
        if (cur != prev) {
            intptr_t lineStart = sci(h, SCI_POSITIONFROMLINE, (uintptr_t)line);
            intptr_t indentPos = sci(h, SCI_GETLINEINDENTPOSITION, (uintptr_t)line);
            sci(h, SCI_DELETERANGE, (uintptr_t)lineStart, indentPos - lineStart);
            sci(h, SCI_INSERTTEXT, (uintptr_t)lineStart, (intptr_t)prev.c_str());
            intptr_t pos = lineStart + (intptr_t)prev.size();
            sci(h, SCI_GOTOPOS, (uintptr_t)pos);
            sci(h, SCI_CHOOSECARETX);
        }
    }
    sci(h, SCI_ENDUNDOACTION);
}

void writeSettings() {
    if (g_ini_path.empty()) return;
    std::string text = std::string("[Settings]\nEnable=") + (g_enable ? "1\n" : "0\n");
    NSData *data = [NSData dataWithBytes:text.data() length:text.size()];
    [data writeToFile:@(g_ini_path.c_str()) atomically:YES];
}

void toggleEnable() {
    g_enable = !g_enable;
    host(NPPM_SETMENUITEMCHECK, (uintptr_t)g_items[0]._cmdID, g_enable);
    writeSettings();
}

} // namespace

NPP_EXPORT void setInfo(struct NppData data) {
    g_npp = data;
    char path[2048] = {};
    host(NPPM_GETPLUGINSCONFIGDIR, sizeof(path), (intptr_t)path);
    if (path[0]) {
        [[NSFileManager defaultManager] createDirectoryAtPath:@(path)
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        g_ini_path = std::string(path) + "/Python Indent.ini";   // same file name as Windows
        NSString *contents = [NSString stringWithContentsOfFile:@(g_ini_path.c_str())
                                                       encoding:NSUTF8StringEncoding error:nil];
        if (contents) {
            NSRange r = [contents rangeOfString:@"Enable="];
            if (r.location != NSNotFound && NSMaxRange(r) < contents.length)
                g_enable = [contents characterAtIndex:NSMaxRange(r)] == '1';
        }
    }
    strncpy(g_items[0]._itemName, "Enable", sizeof(g_items[0]._itemName) - 1);
    g_items[0]._pFunc = toggleEnable;
    g_items[0]._init2Check = g_enable;
    g_items[0]._pShKey = nullptr;
}
NPP_EXPORT const char *getName(void) { return "Python Indent"; }
NPP_EXPORT struct FuncItem *getFuncsArray(int *count) {
    *count = 1;
    return g_items;
}
NPP_EXPORT void beNotified(SCNotification *n) {
    if (!n) return;
    switch (n->nmhdr.code) {
        case SCN_CHARADDED:
            if (n->ch == '\n') g_fire_enter = true;
            break;
        case SCN_UPDATEUI:
            if (g_fire_enter) {
                g_fire_enter = false;
                pythonAutoIndent();
            }
            break;
        case NPPN_SHUTDOWN:
            writeSettings();   // Windows writes from the DLL_PROCESS_DETACH dtor
            break;
    }
}
NPP_EXPORT intptr_t messageProc(uint32_t, uintptr_t, intptr_t) { return 1; }
