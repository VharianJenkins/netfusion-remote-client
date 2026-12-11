package com.carriez.flutter_hbb

import android.app.Application
import android.system.Os
import android.util.Log
import ffi.FFI

class MainApplication : Application() {
    internal val documentStorage by lazy { DocumentStorage(this) }

    @androidx.annotation.Keep
    fun rustDocumentStorage(request: String): String = documentStorage.request(request)

    companion object {
        private const val TAG = "MainApplication"
    }

    override fun onCreate() {
        super.onCreate()
        Log.d(TAG, "App start")
        // Vor dem Laden der Bibliothek: Kunden- oder Techniker-App (src/common.rs)
        Os.setenv("NF_ROLLE", getString(R.string.nf_rolle), true)
        FFI.onAppStart(applicationContext)
    }
}
