package com.airplane.scheduler

import android.os.Build
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsAnimation
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.EventChannel

/** Provides the insets of the keyboard in motion to the open Flutter dialog. */
internal class DialogImeFrames(private val decorView: () -> View) : EventChannel.StreamHandler {
    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        if (Build.VERSION.SDK_INT >= 30) listen(decorView(), events)
    }

    @RequiresApi(30)
    private fun listen(decor: View, events: EventChannel.EventSink) {
        decor.setWindowInsetsAnimationCallback(object : WindowInsetsAnimation.Callback(
            DISPATCH_MODE_CONTINUE_ON_SUBTREE,
        ) {
            private var ime: WindowInsetsAnimation? = null
            private var bottom: Int? = null

            fun send(inset: Int) {
                if (inset == bottom) return
                bottom = inset
                events.success(inset)
            }

            override fun onPrepare(animation: WindowInsetsAnimation) {
                if (animation.typeMask and WindowInsets.Type.ime() == 0) return
                if (ime == null) send(decor.rootWindowInsets?.getInsets(WindowInsets.Type.ime())?.bottom ?: 0)
                ime = animation
            }

            override fun onProgress(
                insets: WindowInsets,
                runningAnimations: MutableList<WindowInsetsAnimation>,
            ): WindowInsets {
                if (ime in runningAnimations) send(insets.getInsets(WindowInsets.Type.ime()).bottom)
                return insets
            }

            override fun onEnd(animation: WindowInsetsAnimation) {
                if (ime !== animation) return
                ime = null
                decor.rootWindowInsets?.let { send(it.getInsets(WindowInsets.Type.ime()).bottom) }
                bottom = null
                events.success(null)
            }
        })
    }

    override fun onCancel(arguments: Any?) {
        if (Build.VERSION.SDK_INT >= 30) decorView().setWindowInsetsAnimationCallback(null)
    }
}
