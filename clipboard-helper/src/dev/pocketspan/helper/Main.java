package dev.pocketspan.helper;

import android.content.ClipData;
import android.content.ClipDescription;
import android.content.IOnPrimaryClipChangedListener;
import android.net.Uri;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.PrintStream;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;

/**
 * Reads the Android clipboard for the "Extended clipboard" option. The Mac starts it through adb and gets
 * everything from its standard output, so it opens no port and can only read the clipboard.
 *
 * Output: the bytes "PSH1", then records: kind (1 byte), length (4 bytes, big-endian), content.
 * Kinds: H is a heartbeat, T is UTF-8 text, I is an image (length of the type, the type, the file).
 */
public final class Main {
    private static final int MAX_TEXT = 1024 * 1024;
    private static final int MAX_IMAGE = 20 * 1024 * 1024;
    /** What the PocketSpan app calls the clips it puts on the clipboard. */
    private static final String OWN_LABEL = "PocketSpan";

    private static Object clipboard;
    private static DataOutputStream out;
    private static long last;

    public static void main(String[] args) throws Exception {
        out = new DataOutputStream(new FileOutputStream(FileDescriptor.out));
        PrintStream nowhere = new PrintStream(new OutputStream() { @Override public void write(int b) {} });
        System.setOut(nowhere); // nothing else may write into the stream
        System.setErr(nowhere);
        Looper.prepareMainLooper();
        IBinder b = (IBinder) Class.forName("android.os.ServiceManager").getMethod("getService", String.class).invoke(null, "clipboard");
        clipboard = Class.forName("android.content.IClipboard$Stub").getMethod("asInterface", IBinder.class).invoke(null, b);

        ClipDescription now = (ClipDescription) call("getPrimaryClipDescription", null);
        last = now == null ? 0 : now.getTimestamp();
        Handler handler = new Handler(Looper.getMainLooper());
        call("addPrimaryClipChangedListener", new IOnPrimaryClipChangedListener.Stub() {
            @Override public void dispatchPrimaryClipChanged() { handler.post(Main::changed); }
        });
        out.writeBytes("PSH1");
        handler.post(new Runnable() {
            @Override public void run() {
                write('H', new byte[0]);
                handler.postDelayed(this, 30_000);
            }
        });
        Looper.loop();
    }

    /** Android shows a message for every read, so the description, which has no content, is checked first. */
    private static void changed() {
        try {
            ClipDescription d = (ClipDescription) call("getPrimaryClipDescription", null);
            if (d == null || d.getTimestamp() == last) return;
            last = d.getTimestamp();
            if (OWN_LABEL.contentEquals(d.getLabel() == null ? "" : d.getLabel())) return;
            if (d.getExtras() != null && d.getExtras().getBoolean(ClipDescription.EXTRA_IS_SENSITIVE)) return;
            if (!d.hasMimeType("text/*") && !d.hasMimeType("image/*")) return;
            ClipData c = (ClipData) call("getPrimaryClip", null);
            if (c == null || c.getItemCount() == 0) return;
            ClipData.Item item = c.getItemAt(0);
            CharSequence text = item.getText();
            if (text != null && text.length() > 0) {
                byte[] utf8 = text.toString().getBytes(StandardCharsets.UTF_8);
                if (utf8.length <= MAX_TEXT) write('T', utf8);
            } else if (item.getUri() != null && d.hasMimeType("image/*")) {
                image(d.filterMimeTypes("image/*")[0], item.getUri());
            }
        } catch (Exception e) {
            // One clip that cannot be read must not stop the helper.
        }
    }

    private static void image(String mime, Uri uri) throws IOException {
        Process p = new ProcessBuilder("content", "read", "--uri", uri.toString()).redirectError(new java.io.File("/dev/null")).start();
        ByteArrayOutputStream file = new ByteArrayOutputStream();
        try (InputStream in = p.getInputStream()) {
            byte[] part = new byte[65536];
            for (int n; (n = in.read(part)) > 0; ) {
                file.write(part, 0, n);
                if (file.size() > MAX_IMAGE) return;
            }
        } finally {
            p.destroy();
        }
        if (file.size() == 0) return;
        byte[] type = mime.getBytes(StandardCharsets.UTF_8);
        ByteArrayOutputStream content = new ByteArrayOutputStream(file.size() + 64);
        content.write(type.length);
        content.write(type);
        file.writeTo(content);
        write('I', content.toByteArray());
    }

    /** The Mac is gone when writing fails, so there is nothing left to do. */
    private static void write(char kind, byte[] content) {
        try {
            out.writeByte(kind);
            out.writeInt(content.length);
            out.write(content);
            out.flush();
        } catch (IOException e) {
            Runtime.getRuntime().halt(0);
        }
    }

    /** Calls the hidden IClipboard. Its parameters differ between Android versions, so they are filled in by type. */
    private static Object call(String name, Object listener) throws Exception {
        for (Method m : Class.forName("android.content.IClipboard").getMethods()) {
            if (!m.getName().equals(name)) continue;
            Class<?>[] types = m.getParameterTypes();
            Object[] values = new Object[types.length];
            boolean packageGiven = false;
            for (int i = 0; i < types.length; i++) {
                if (types[i] == String.class) {
                    values[i] = packageGiven ? null : "com.android.shell";
                    packageGiven = true;
                } else if (types[i] == int.class) values[i] = 0;
                else if (types[i] == boolean.class) values[i] = false;
                else values[i] = listener;
            }
            return m.invoke(clipboard, values);
        }
        throw new NoSuchMethodException(name);
    }
}
