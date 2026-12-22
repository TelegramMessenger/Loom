package org.telegram.loom.android.test;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.os.Bundle;
import android.os.Debug;
import android.os.ParcelFileDescriptor;
import android.os.SystemClock;
import android.text.InputType;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.ExtractedText;
import android.view.inputmethod.ExtractedTextRequest;
import android.view.inputmethod.InputConnection;
import android.view.inputmethod.SurroundingText;

import org.telegram.loom.android.LoomActivity;

import java.io.BufferedReader;
import java.io.FileReader;
import java.io.InputStream;
import java.util.Arrays;
import java.util.Locale;
import java.util.concurrent.Callable;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;

public class ImeInstrumentation extends Instrumentation {
    private static final float SEARCH_X = 360f;
    private static final float SEARCH_Y = 320f;
    private static final float NOTE_X = 360f;
    private static final float NOTE_Y = 470f;
    private static final float NEXT_X = 360f;
    private static final float NEXT_Y = 620f;

    @Override
    public void onCreate(Bundle arguments) {
        super.onCreate(arguments);
        start();
    }

    @Override
    public void onStart() {
        Bundle results = new Bundle();
        LoomActivity activity = null;
        try {
            Intent intent = new Intent(Intent.ACTION_MAIN);
            intent.setClassName(getTargetContext().getPackageName(), LoomActivity.class.getName());
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
            activity = (LoomActivity) startActivitySync(intent);
            SystemClock.sleep(800);

            runAll(activity, results);
            results.putString("status", "PASS");
            finish(Activity.RESULT_OK, results);
        } catch (Throwable t) {
            results.putString("status", "FAIL");
            results.putString("error", t.getClass().getSimpleName() + ": " + t.getMessage());
            finish(Activity.RESULT_CANCELED, results);
        } finally {
            if (activity != null) {
                LoomActivity target = activity;
                runOnMainSync(() -> target.setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED));
            }
        }
    }

    private void runAll(LoomActivity activity, Bundle results) throws Exception {
        long searchSession = tapAndWaitSessionChange(activity, SEARCH_X, SEARCH_Y, 0);
        assertTrue(searchSession > 0, "Expected search field focus session");
        EditorInfo searchInfo = new EditorInfo();
        InputConnection searchIc = createConnection(activity, searchInfo);
        assertTrue(searchIc != null, "Expected non-null InputConnection for SearchField");
        assertEquals(EditorInfo.IME_ACTION_SEARCH, searchInfo.imeOptions & EditorInfo.IME_MASK_ACTION, "Expected IME_ACTION_SEARCH");
        assertTrue(onUi(activity, () -> activity.getInputView().onCheckIsTextEditor()), "Expected onCheckIsTextEditor true");

        assertTrue(onUi(activity, () -> searchIc.commitText("hello world", 1)), "commit hello world");
        waitPresented(activity);
        assertEquals("hello world", activity.getCurrentText(), "text after commit");
        assertEquals("world", String.valueOf(onUi(activity, () -> searchIc.getTextBeforeCursor(5, 0))), "before cursor");
        assertEquals("", String.valueOf(onUi(activity, () -> searchIc.getTextAfterCursor(5, 0))), "after cursor");
        ExtractedText extracted = onUi(activity, () -> searchIc.getExtractedText(new ExtractedTextRequest(), 0));
        assertTrue(extracted != null, "extracted text");
        assertEquals("hello world", extracted.text.toString(), "extracted string");
        assertEquals(11, extracted.selectionStart, "extracted selStart");
        assertEquals(11, extracted.selectionEnd, "extracted selEnd");

        assertTrue(onUi(activity, () -> searchIc.setSelection(6, 11)), "select world");
        waitPresented(activity);
        assertEquals("world", String.valueOf(onUi(activity, () -> searchIc.getSelectedText(0))), "selected text");
        SurroundingText surrounding = onUi(activity, () -> searchIc.getSurroundingText(6, 0, 0));
        assertTrue(surrounding != null, "surrounding text");
        assertEquals("hello world", surrounding.getText().toString(), "surrounding string");
        assertEquals(6, surrounding.getSelectionStart(), "surrounding selStart");
        assertEquals(11, surrounding.getSelectionEnd(), "surrounding selEnd");
        assertEquals(0, surrounding.getOffset(), "surrounding offset");

        assertTrue(onUi(activity, () -> searchIc.commitText("loom", 1)), "replace selection");
        waitPresented(activity);
        assertEquals("hello loom", activity.getCurrentText(), "after selection replacement");

        assertTrue(onUi(activity, () -> searchIc.replaceText(0, 5, "hi", 1, null)), "replaceText");
        waitPresented(activity);
        assertEquals("hi loom", activity.getCurrentText(), "after replaceText");

        assertTrue(onUi(activity, () -> searchIc.setSelection(-50, 999)), "clamped selection");
        waitPresented(activity);
        assertEquals(0, activity.getCurrentSelectionStart(), "clamped selStart");
        assertEquals(7, activity.getCurrentSelectionEnd(), "clamped selEnd");
        assertTrue(onUi(activity, () -> searchIc.setSelection(7, 7)), "collapse selection");
        waitPresented(activity);
        assertTrue(onUi(activity, () -> searchIc.setComposingRegion(999, -5)), "clamped composing region");
        waitPresented(activity);
        assertEquals(0, activity.getCurrentComposingStart(), "clamped compStart");
        assertEquals(7, activity.getCurrentComposingEnd(), "clamped compEnd");
        assertTrue(!onUi(activity, () -> searchIc.deleteSurroundingText(-1, 0)), "negative delete rejected");
        assertTrue(onUi(activity, () -> searchIc.finishComposingText()), "finish composing");
        waitPresented(activity);

        assertTrue(onUi(activity, () -> searchIc.setSelection(0, 100)), "select all for clear");
        assertTrue(onUi(activity, () -> searchIc.commitText("", 1)), "clear search");
        waitPresented(activity);
        assertEquals("", activity.getCurrentText(), "cleared search");

        sendKeyDownUpSync(KeyEvent.KEYCODE_A);
        waitCondition(() -> "a".equals(activity.getCurrentText()), 2000, "hardware key types text");
        assertTrue(onUi(activity, () -> searchIc.setSelection(0, 100)), "select typed key");
        assertTrue(onUi(activity, () -> searchIc.commitText("", 1)), "clear typed key");
        waitPresented(activity);

        long commitsBeforeLatin = activity.getCommitCount();
        for (String step : new String[]{"t", "te", "teh"}) {
            assertTrue(onUi(activity, () -> searchIc.setComposingText(step, 1)), "latin compose " + step);
        }
        waitPresented(activity);
        assertEquals("teh", activity.getCurrentText(), "latin composing text");
        assertEquals(0, activity.getCurrentComposingStart(), "latin compStart");
        assertEquals(3, activity.getCurrentComposingEnd(), "latin compEnd");
        assertEquals(commitsBeforeLatin, activity.getCommitCount(), "no premature commit during latin compose");

        onUi(activity, () -> {
            assertTrue(searchIc.beginBatchEdit(), "begin batch");
            assertTrue(searchIc.commitText("the", 1), "batch commit word");
            assertTrue(searchIc.commitText(" ", 1), "batch commit space");
            assertTrue(searchIc.endBatchEdit(), "end batch");
            return true;
        });
        waitPresented(activity);
        assertEquals("the ", activity.getCurrentText(), "latin autocorrected text");
        assertEquals(4, activity.getCurrentSelectionStart(), "latin selStart");
        assertEquals(4, activity.getCurrentSelectionEnd(), "latin selEnd");
        assertEquals(-1, activity.getCurrentComposingStart(), "latin comp cleared");
        assertEquals(commitsBeforeLatin + 1, activity.getCommitCount(), "latin single final commit");

        long noteSession = tapAndWaitSessionChange(activity, NOTE_X, NOTE_Y, searchSession);
        assertTrue(noteSession > searchSession, "note session incremented");
        EditorInfo noteInfo = new EditorInfo();
        InputConnection noteIc = createConnection(activity, noteInfo);
        assertTrue(noteIc != null, "note InputConnection");
        assertTrue((noteInfo.inputType & InputType.TYPE_TEXT_FLAG_MULTI_LINE) != 0, "multiline inputType");
        assertEquals(EditorInfo.IME_ACTION_NONE, noteInfo.imeOptions & EditorInfo.IME_MASK_ACTION, "multiline IME_ACTION_NONE");

        long commitsBeforeCjk = activity.getCommitCount();
        for (String step : new String[]{"n", "ni", "nih", "niha", "nihao"}) {
            assertTrue(onUi(activity, () -> noteIc.setComposingText(step, 1)), "cjk compose " + step);
        }
        waitPresented(activity);
        assertEquals("nihao", activity.getCurrentText(), "cjk composing text");
        assertEquals(0, activity.getCurrentComposingStart(), "cjk compStart");
        assertEquals(5, activity.getCurrentComposingEnd(), "cjk compEnd");
        assertEquals(commitsBeforeCjk, activity.getCommitCount(), "no premature commit during cjk compose");

        assertTrue(onUi(activity, () -> noteIc.commitText("\u4F60\u597D", 1)), "cjk commit");
        waitPresented(activity);
        assertEquals("\u4F60\u597D", activity.getCurrentText(), "cjk committed text");
        assertEquals(2, activity.getCurrentSelectionStart(), "cjk selStart");
        assertEquals(2, activity.getCurrentSelectionEnd(), "cjk selEnd");
        assertEquals(-1, activity.getCurrentComposingStart(), "cjk comp cleared");
        assertEquals(commitsBeforeCjk + 1, activity.getCommitCount(), "cjk single final commit");

        assertTrue(onUi(activity, () -> noteIc.sendKeyEvent(new KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_ENTER))), "multiline enter");
        assertTrue(onUi(activity, () -> noteIc.commitText("\u4E16\u754C", 1)), "second line cjk");
        waitPresented(activity);
        assertEquals("\u4F60\u597D\n\u4E16\u754C", activity.getCurrentText(), "multiline cjk text");

        String emojiTail = " \uD83D\uDC4B\uD83C\uDFFD\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67\u200D\uD83D\uDC66\uD83D\uDE00";
        assertTrue(onUi(activity, () -> noteIc.commitText(emojiTail, 1)), "commit emojis");
        waitPresented(activity);
        assertEquals("\u4F60\u597D\n\u4E16\u754C" + emojiTail, activity.getCurrentText(), "emoji text");

        assertTrue(onUi(activity, () -> noteIc.deleteSurroundingText(1, 0)), "delete grinning face");
        waitPresented(activity);
        assertEquals("\u4F60\u597D\n\u4E16\u754C \uD83D\uDC4B\uD83C\uDFFD\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67\u200D\uD83D\uDC66", activity.getCurrentText(), "after delete grinning face");

        assertTrue(onUi(activity, () -> noteIc.deleteSurroundingText(1, 0)), "delete zwj family");
        waitPresented(activity);
        assertEquals("\u4F60\u597D\n\u4E16\u754C \uD83D\uDC4B\uD83C\uDFFD", activity.getCurrentText(), "after delete zwj family");

        assertTrue(onUi(activity, () -> noteIc.deleteSurroundingTextInCodePoints(1, 0)), "delete skin tone wave");
        waitPresented(activity);
        assertEquals("\u4F60\u597D\n\u4E16\u754C ", activity.getCurrentText(), "after delete skin tone wave");

        assertTrue(onUi(activity, () -> noteIc.sendKeyEvent(new KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DEL))), "delete space via KEYCODE_DEL");
        waitPresented(activity);
        assertEquals("\u4F60\u597D\n\u4E16\u754C", activity.getCurrentText(), "after delete space");
        assertValidSelection(activity, "after emoji deletions");

        long actionSearchSession = tapAndWaitSessionChange(activity, SEARCH_X, SEARCH_Y, noteSession);
        InputConnection actionIc = createConnection(activity, new EditorInfo());
        assertTrue(onUi(activity, () -> actionIc.setSelection(0, 100)), "select search");
        assertTrue(onUi(activity, () -> actionIc.commitText("telegram", 1)), "commit telegram");
        assertTrue(onUi(activity, () -> actionIc.performEditorAction(EditorInfo.IME_ACTION_SEARCH)), "IME_ACTION_SEARCH");
        waitPresented(activity);
        waitCondition(() -> "submit search telegram".equals(activity.getLastAction()), 2000, "search submit action");

        sendKeyDownUpSync(KeyEvent.KEYCODE_TAB);
        long tabSession = waitSessionChange(activity, actionSearchSession);
        long now = SystemClock.uptimeMillis();
        sendKeySync(new KeyEvent(now, now, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_TAB, 0, KeyEvent.META_SHIFT_ON | KeyEvent.META_SHIFT_LEFT_ON));
        sendKeySync(new KeyEvent(now, now, KeyEvent.ACTION_UP, KeyEvent.KEYCODE_TAB, 0, KeyEvent.META_SHIFT_ON | KeyEvent.META_SHIFT_LEFT_ON));
        long shiftTabSession = waitSessionChange(activity, tabSession);
        waitPresented(activity);
        assertEquals("telegram", activity.getCurrentText(), "Shift+Tab moved focus back");

        InputConnection nextIc = createConnection(activity, new EditorInfo());
        assertTrue(onUi(activity, () -> nextIc.performEditorAction(EditorInfo.IME_ACTION_NEXT)), "IME_ACTION_NEXT");
        long afterNextSession = waitSessionChange(activity, shiftTabSession);
        assertTrue(afterNextSession > shiftTabSession, "IME_ACTION_NEXT moved focus");
        assertTrue((activity.getActiveFlags() & LoomActivity.FLAG_MULTILINE) != 0, "IME_ACTION_NEXT focused multiline note");

        InputConnection rotIc = createConnection(activity, new EditorInfo());
        assertTrue(onUi(activity, () -> rotIc.setComposingText("rot", 1)), "compose before rotation");
        waitPresented(activity);
        assertEquals("\u4F60\u597D\n\u4E16\u754Crot", activity.getCurrentText(), "pre-rotation text");

        runOnMainSync(() -> activity.setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE));
        SystemClock.sleep(700);
        assertEquals(afterNextSession, activity.getActiveSession(), "session preserved across landscape rotation");
        assertEquals("\u4F60\u597D\n\u4E16\u754Crot", activity.getCurrentText(), "text preserved across landscape rotation");
        assertValidSelection(activity, "landscape rotation");

        assertTrue(onUi(activity, () -> rotIc.commitText("ated", 1)), "commit after landscape rotation");
        waitPresented(activity);
        assertEquals("\u4F60\u597D\n\u4E16\u754Cated", activity.getCurrentText(), "post-rotation commit");

        runOnMainSync(() -> activity.setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_PORTRAIT));
        SystemClock.sleep(700);
        assertEquals(afterNextSession, activity.getActiveSession(), "session preserved across portrait rotation");
        assertEquals("\u4F60\u597D\n\u4E16\u754Cated", activity.getCurrentText(), "text preserved across portrait rotation");
        assertValidSelection(activity, "portrait rotation");

        sendKeyDownUpSync(KeyEvent.KEYCODE_BACK);
        waitCondition(() -> activity.getActiveSession() == 0, 2000, "Back clears focus");

        Configuration configuration = activity.getResources().getConfiguration();
        boolean night = (configuration.uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        float fontScale = configuration.fontScale;
        for (String command : new String[]{
                "cmd uimode night " + (night ? "no" : "yes"), "cmd uimode night " + (night ? "yes" : "no"),
                "settings put system font_scale " + (fontScale == 1.3f ? 1.0f : 1.3f), "settings put system font_scale " + fontScale
        }) {
            shell(command);
            SystemClock.sleep(700);
            assertTrue(!activity.isDestroyed(), "activity recreated by " + command);
        }

        long curSession = tapAndWaitSessionChange(activity, SEARCH_X, SEARCH_Y, 0);
        InputConnection curIc = createConnection(activity, new EditorInfo());
        long staleBefore = activity.getNativeMetrics()[5];
        for (int swap = 0; swap < 50; swap++) {
            final int swapIndex = swap;
            InputConnection staleIc = curIc;
            long prevSession = curSession;
            boolean toNext = (swapIndex % 2 == 0);
            if (toNext) {
                assertTrue(onUi(activity, () -> staleIc.setComposingText("s" + swapIndex, 1)), "compose before swap " + swapIndex);
                curSession = tapAndWaitSessionChange(activity, NEXT_X, NEXT_Y, prevSession);
            } else {
                curSession = tapAndWaitSessionChange(activity, SEARCH_X, SEARCH_Y, prevSession);
            }
            curIc = createConnection(activity, new EditorInfo());
            assertTrue(curIc != null, "new connection on swap " + swap);

            assertTrue(!onUi(activity, () -> staleIc.setComposingText("STALE", 1)), "stale compose rejected");
            assertTrue(!onUi(activity, () -> staleIc.commitText("LEAKED", 1)), "stale commit rejected");
            assertTrue(!onUi(activity, () -> staleIc.deleteSurroundingText(1, 0)), "stale delete rejected");
            assertTrue(!onUi(activity, () -> staleIc.setSelection(0, 1)), "stale select rejected");
            assertTrue(!onUi(activity, () -> staleIc.replaceText(0, 0, "LEAKED", 1, null)), "stale replace rejected");
            assertTrue(!onUi(activity, () -> staleIc.performEditorAction(EditorInfo.IME_ACTION_SEARCH)), "stale action rejected");

            assertValidSelection(activity, "swap " + swap);
            assertEquals(-1, activity.getCurrentComposingStart(), "no stale composing on swap " + swap);
            if (toNext) {
                assertEquals("", activity.getCurrentText(), "no text leaked into next field on swap " + swap);
            }
        }
        long staleDelta = activity.getNativeMetrics()[5] - staleBefore;
        assertTrue(staleDelta >= 300, "expected >= 300 stale rejections, got " + staleDelta);

        long doneSession = tapAndWaitSessionChange(activity, NEXT_X, NEXT_Y, curSession);
        InputConnection doneIc = createConnection(activity, new EditorInfo());
        assertEquals("", activity.getCurrentText(), "next field still empty after 50 swaps");
        assertTrue(onUi(activity, () -> doneIc.performEditorAction(EditorInfo.IME_ACTION_DONE)), "IME_ACTION_DONE");
        waitCondition(() -> activity.getActiveSession() == 0, 2000, "IME_ACTION_DONE dismisses focus");

        long benchSession = tapAndWaitSessionChange(activity, SEARCH_X, SEARCH_Y, 0);
        waitCondition(activity::isSoftKeyboardVisible, 1500, "keyboard visible before bench");
        SystemClock.sleep(500);
        InputConnection benchIc = createConnection(activity, new EditorInfo());
        assertTrue(onUi(activity, () -> benchIc.setSelection(0, 1000)), "select all before bench");
        assertTrue(onUi(activity, () -> benchIc.commitText("", 1)), "clear before bench");
        waitPresented(activity);

        int totalEdits = 200;
        long[] submitUs = new long[totalEdits];
        long[] presentUs = new long[totalEdits];
        for (int i = 0; i < totalEdits; i++) {
            int step = i;
            if (step % 4 == 0) {
                assertTrue(onUi(activity, () -> benchIc.setComposingText("a", 1)), "bench compose " + step);
            } else if (step % 4 == 1) {
                assertTrue(onUi(activity, () -> benchIc.setComposingText("ab", 1)), "bench compose2 " + step);
            } else if (step % 4 == 2) {
                assertTrue(onUi(activity, () -> benchIc.commitText("x", 1)), "bench commit " + step);
            } else {
                assertTrue(onUi(activity, () -> benchIc.deleteSurroundingText(1, 0)), "bench delete " + step);
            }
            long[] m = waitPresented(activity);
            presentUs[i] = m[3];
            submitUs[i] = m[4];
        }
        Arrays.sort(submitUs);
        Arrays.sort(presentUs);
        double submitP50 = submitUs[totalEdits / 2] / 1000.0;
        double submitP95 = submitUs[(int) Math.ceil(totalEdits * 0.95) - 1] / 1000.0;
        double presentP50 = presentUs[totalEdits / 2] / 1000.0;
        double presentP95 = presentUs[(int) Math.ceil(totalEdits * 0.95) - 1] / 1000.0;
        double presentMax = presentUs[totalEdits - 1] / 1000.0;

        Debug.MemoryInfo memInfo = new Debug.MemoryInfo();
        Debug.getMemoryInfo(memInfo);
        long peakRssKb = readProcStatusKb("VmHWM:");
        long curRssKb = readProcStatusKb("VmRSS:");

        results.putString("edits", String.valueOf(totalEdits));
        results.putString("submit_p50_ms", String.format(Locale.US, "%.3f", submitP50));
        results.putString("submit_p95_ms", String.format(Locale.US, "%.3f", submitP95));
        results.putString("present_p50_ms", String.format(Locale.US, "%.3f", presentP50));
        results.putString("present_p95_ms", String.format(Locale.US, "%.3f", presentP95));
        results.putString("present_max_ms", String.format(Locale.US, "%.3f", presentMax));
        results.putString("stale_rejected", String.valueOf(staleDelta));
        results.putString("focus_swaps", "50");
        results.putString("pss_kb", String.valueOf(memInfo.getTotalPss()));
        results.putString("rss_kb", String.valueOf(curRssKb));
        results.putString("peak_rss_kb", String.valueOf(peakRssKb));

        assertTrue(submitP95 < 33.0, "submit p95 exceeded 33ms: " + submitP95);
        assertTrue(presentP95 < 33.0, "present p95 exceeded 33ms: " + presentP95);
    }

    private static long readProcStatusKb(String prefix) {
        try (BufferedReader reader = new BufferedReader(new FileReader("/proc/self/status"))) {
            String line;
            while ((line = reader.readLine()) != null) {
                if (line.startsWith(prefix)) {
                    String digits = line.substring(prefix.length()).trim().split("\\s+")[0];
                    return Long.parseLong(digits);
                }
            }
        } catch (Exception ignored) {
        }
        return 0;
    }

    private void shell(String command) throws Exception {
        try (InputStream output = new ParcelFileDescriptor.AutoCloseInputStream(getUiAutomation().executeShellCommand(command))) {
            while (output.read() != -1) {
            }
        }
    }

    private <T> T onUi(LoomActivity activity, Callable<T> task) throws Exception {
        FutureTask<T> future = new FutureTask<>(task);
        activity.runOnUiThread(future);
        return future.get(5, TimeUnit.SECONDS);
    }

    private InputConnection createConnection(LoomActivity activity, EditorInfo info) throws Exception {
        return onUi(activity, () -> activity.getInputView().onCreateInputConnection(info));
    }

    private void tap(float x, float y) {
        long downTime = SystemClock.uptimeMillis();
        MotionEvent down = MotionEvent.obtain(downTime, downTime, MotionEvent.ACTION_DOWN, x, y, 0);
        MotionEvent up = MotionEvent.obtain(downTime, downTime + 25, MotionEvent.ACTION_UP, x, y, 0);
        try {
            sendPointerSync(down);
            sendPointerSync(up);
        } finally {
            down.recycle();
            up.recycle();
        }
    }

    private long tapAndWaitSessionChange(LoomActivity activity, float x, float y, long previous) throws Exception {
        tap(x, y);
        return waitSessionChange(activity, previous);
    }

    private long waitSessionChange(LoomActivity activity, long previous) throws Exception {
        long deadline = SystemClock.uptimeMillis() + 3000;
        while (SystemClock.uptimeMillis() < deadline) {
            long current = activity.getActiveSession();
            if (current != previous && current != 0) {
                runOnMainSync(() -> {});
                SystemClock.sleep(50);
                runOnMainSync(() -> {});
                return current;
            }
            SystemClock.sleep(10);
        }
        throw new AssertionError("Timed out waiting for focus session change from " + previous);
    }

    private long[] waitPresented(LoomActivity activity) throws Exception {
        long deadline = SystemClock.uptimeMillis() + 3000;
        while (SystemClock.uptimeMillis() < deadline) {
            long[] m = activity.getNativeMetrics();
            if (m != null && m.length >= 7 && m[1] > 0 && m[2] >= m[1]) {
                SystemClock.sleep(2);
                return m;
            }
            SystemClock.sleep(1);
        }
        throw new AssertionError("Timed out waiting for presented edit");
    }

    private void waitCondition(Callable<Boolean> predicate, long timeoutMs, String message) throws Exception {
        long deadline = SystemClock.uptimeMillis() + timeoutMs;
        while (SystemClock.uptimeMillis() < deadline) {
            if (Boolean.TRUE.equals(predicate.call())) {
                return;
            }
            SystemClock.sleep(15);
        }
        throw new AssertionError("Timed out: " + message);
    }

    private void assertValidSelection(LoomActivity activity, String label) {
        String text = activity.getCurrentText();
        int len = text.length();
        int s = activity.getCurrentSelectionStart();
        int e = activity.getCurrentSelectionEnd();
        assertTrue(s >= 0 && e >= s && e <= len, "Invalid selection (" + s + "," + e + ") for len " + len + " at " + label);
        int cs = activity.getCurrentComposingStart();
        int ce = activity.getCurrentComposingEnd();
        if (cs != -1 || ce != -1) {
            assertTrue(cs >= 0 && ce > cs && ce <= len, "Invalid composing (" + cs + "," + ce + ") for len " + len + " at " + label);
        }
    }

    private static void assertTrue(boolean condition, String message) {
        if (!condition) {
            throw new AssertionError(message);
        }
    }

    private static void assertEquals(Object expected, Object actual, String message) {
        if (expected == null ? actual != null : !expected.equals(actual)) {
            throw new AssertionError(message + " expected=<" + expected + "> actual=<" + actual + ">");
        }
    }
}
