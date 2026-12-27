package com.studyhub.backup;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.provider.DocumentsContract;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;

public class BackupStoragePlugin implements FlutterPlugin, ActivityAware,
        MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener {
    private static final int PICK = 8124;
    private static BackupStoragePlugin lockOwner;
    private Context context;
    private Activity activity;
    private MethodChannel channel;
    private MethodChannel.Result pickerResult;
    private final ExecutorService executor = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());

    @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "studyhub/backup_storage");
        channel.setMethodCallHandler(this);
    }
    @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        synchronized (BackupStoragePlugin.class) {
            if (lockOwner == this) lockOwner = null;
        }
        executor.shutdown();
    }
    @Override public void onAttachedToActivity(ActivityPluginBinding binding) {
        activity = binding.getActivity();
        binding.addActivityResultListener(this);
    }
    @Override public void onDetachedFromActivityForConfigChanges() { activity = null; }
    @Override public void onReattachedToActivityForConfigChanges(ActivityPluginBinding b) {
        onAttachedToActivity(b);
    }
    @Override public void onDetachedFromActivity() {
        activity = null;
        if (pickerResult != null) {
            pickerResult.success(null);
            pickerResult = null;
        }
    }
    @Override public boolean onActivityResult(int request, int result, Intent data) {
        if (request != PICK || pickerResult == null) return false;
        MethodChannel.Result pending = pickerResult;
        pickerResult = null;
        if (result != Activity.RESULT_OK || data == null || data.getData() == null) {
            pending.success(null);
            return true;
        }
        try {
            Uri uri = data.getData();
            int flags = data.getFlags() & (Intent.FLAG_GRANT_READ_URI_PERMISSION
                    | Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
            context.getContentResolver().takePersistableUriPermission(uri, flags);
            pending.success(uri.toString());
        } catch (Exception e) {
            pending.error("folder", "Could not retain access to this folder.", null);
        }
        return true;
    }
    @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        if (call.method.equals("acquire") || call.method.equals("release")) {
            synchronized (BackupStoragePlugin.class) {
                if (call.method.equals("acquire")) {
                    boolean available = lockOwner == null;
                    if (available) lockOwner = this;
                    result.success(available);
                } else {
                    if (lockOwner == this) lockOwner = null;
                    result.success(null);
                }
            }
            return;
        }
        if (call.method.equals("pick")) {
            if (activity == null || pickerResult != null) {
                result.error("folder", "Folder picker is unavailable.", null);
                return;
            }
            pickerResult = result;
            Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
            intent.putExtra(Intent.EXTRA_LOCAL_ONLY, true);
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION
                | Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
            activity.startActivityForResult(intent, PICK);
            return;
        }
        executor.execute(() -> {
            try {
                Object value = execute(call);
                main.post(() -> result.success(value));
            } catch (Exception e) {
                main.post(() -> result.error("storage",
                    "Cannot access backup folder. Check permission and free storage.", null));
            }
        });
    }
    private Uri root(String tree) {
        Uri uri = Uri.parse(tree);
        return DocumentsContract.buildDocumentUriUsingTree(uri,
            DocumentsContract.getTreeDocumentId(uri));
    }
    private Object execute(MethodCall call) throws Exception {
        if (call.method.equals("list")) {
            String tree = call.argument("tree");
            Uri uri = Uri.parse(tree);
            Uri children = DocumentsContract.buildChildDocumentsUriUsingTree(uri,
                DocumentsContract.getTreeDocumentId(uri));
            ArrayList<Map<String, Object>> values = new ArrayList<>();
            String[] projection = {
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_SIZE
            };
            try (Cursor cursor = context.getContentResolver().query(
                    children, projection, null, null, null)) {
                if (cursor == null) throw new Exception("No folder");
                while (cursor.moveToNext()) {
                    Map<String, Object> item = new HashMap<>();
                    item.put("uri", DocumentsContract.buildDocumentUriUsingTree(
                        uri, cursor.getString(0)).toString());
                    item.put("name", cursor.getString(1));
                    item.put("size", cursor.getLong(2));
                    values.add(item);
                }
            }
            return values;
        }
        if (call.method.equals("write")) {
            String tree = call.argument("tree");
            String name = call.argument("name");
            String path = call.argument("path");
            Uri uri = DocumentsContract.createDocument(context.getContentResolver(),
                root(tree), "application/octet-stream", name);
            if (uri == null) throw new Exception("Cannot create");
            try {
                try (InputStream in = new FileInputStream(path);
                     OutputStream out = context.getContentResolver().openOutputStream(uri, "w")) {
                    if (out == null) throw new Exception("No output");
                    copy(in, out);
                }
                // Providers need not support atomic rename: completion is marked by the
                // authenticated trailer; partial files never pass backup verification.
                return uri.toString();
            } catch (Exception e) {
                DocumentsContract.deleteDocument(context.getContentResolver(), uri);
                throw e;
            }
        }
        if (call.method.equals("read")) {
            String uri = call.argument("uri");
            String path = call.argument("path");
            Uri inputUri = Uri.parse(uri);
            try (InputStream in = "file".equals(inputUri.getScheme())
                     ? new FileInputStream(inputUri.getPath())
                     : context.getContentResolver().openInputStream(inputUri);
                 OutputStream out = new FileOutputStream(path)) {
                if (in == null) throw new Exception("No input");
                copy(in, out);
            }
            return null;
        }
        if (call.method.equals("delete")) {
            String uri = call.argument("uri");
            return DocumentsContract.deleteDocument(context.getContentResolver(), Uri.parse(uri));
        }
        if (call.method.equals("commit")) {
            String uri = call.argument("uri");
            String name = call.argument("name");
            Uri renamed = DocumentsContract.renameDocument(
                context.getContentResolver(), Uri.parse(uri), name);
            if (renamed == null) throw new Exception("Cannot finalize");
            return renamed.toString();
        }
        throw new Exception("Unknown operation");
    }
    private void copy(InputStream in, OutputStream out) throws Exception {
        byte[] buffer = new byte[65536];
        int count;
        while ((count = in.read(buffer)) != -1) out.write(buffer, 0, count);
        out.flush();
    }
}
