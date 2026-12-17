package dev.local.herdrchat.ui

import android.Manifest
import android.content.pm.PackageManager
import android.util.Size
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import dev.local.herdrchat.net.PairParseOutcome
import dev.local.herdrchat.net.QrDecode
import dev.local.herdrchat.net.YPlane
import dev.local.herdrchat.net.parsePairPayload
import dev.local.herdrchat.ui.theme.C
import java.util.concurrent.Executors
import kotlin.math.min

/**
 * 扫码配对页（DESIGN.md scan-frame）：扫 Mac 菜单栏的配对二维码直连，手输仍是 fallback。
 * `onConnect(排第一的地址, token, 其余地址)`：码里带着这台 Mac 全部能连的地址（multi-network），连不上时挨个往下试。
 */
@Composable
fun ScanPairScreen(onBack: () -> Unit, onConnect: (String, String, List<String>) -> Unit) {
    val context = LocalContext.current
    val mainExecutor = remember { ContextCompat.getMainExecutor(context) }
    var granted by remember {
        mutableStateOf(
            ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) ==
                PackageManager.PERMISSION_GRANTED,
        )
    }
    val permissionLauncher =
        rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted = it }
    LaunchedEffect(Unit) {
        if (!granted) permissionLauncher.launch(Manifest.permission.CAMERA)
    }

    var notice by remember { mutableStateOf<String?>(null) }
    var consumed by remember { mutableStateOf(false) }

    fun handleScanned(text: String) {
        if (consumed) return
        when (val outcome = parsePairPayload(text)) {
            is PairParseOutcome.Ok -> {
                consumed = true
                onConnect(
                    "${outcome.payload.host}:${outcome.payload.port}",
                    outcome.payload.token,
                    outcome.payload.addresses.drop(1),
                )
                onBack() // 引导页入口：prefs 落库后 NavHost 自动切 Main；设置页入口：退回设置
            }
            PairParseOutcome.NewerVersion -> notice = "配对码版本太新，请升级 app"
            PairParseOutcome.NotPairCode -> notice = "不是 herdr 配对码"
        }
    }

    Column(Modifier.fillMaxSize().background(C.Bg)) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "返回", tint = C.T2) }
            Text("扫码配对", fontSize = 19.sp, color = C.T1, fontWeight = FontWeight.SemiBold)
        }
        Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
            if (granted) {
                CameraPreview(onText = { text -> mainExecutor.execute { handleScanned(text) } })
                ScanFrame(notice)
            } else {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("需要相机权限才能扫码\n可在系统设置中开启", fontSize = 13.sp, color = C.T2, textAlign = TextAlign.Center)
                    Spacer(Modifier.height(20.dp))
                    Text(
                        "手动输入",
                        fontSize = 14.sp,
                        color = C.T1,
                        modifier = Modifier
                            .pillGlass() // 次按钮 = 玻璃胶囊；总规矩 7：裁形在 clickable 之前
                            .clickable { onBack() }
                            .padding(horizontal = 28.dp, vertical = 12.dp),
                    )
                }
            }
        }
        Text(
            "对准 Mac 菜单栏 → 显示配对二维码",
            fontSize = 13.sp,
            color = C.T2,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth().padding(bottom = 28.dp),
        )
    }
}

/** 取景框（DESIGN.md scan-frame）：居中 260dp 方形 + text-primary 色四角描边，框下错误提示。 */
@Composable
private fun ScanFrame(notice: String?) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Canvas(Modifier.fillMaxWidth().padding(horizontal = 40.dp).height(260.dp)) {
            val side = min(size.width, size.height)
            val left = (size.width - side) / 2
            val top = (size.height - side) / 2
            val right = left + side
            val bottom = top + side
            val arm = side * 0.14f
            val stroke = 3.dp.toPx()
            fun corner(x: Float, y: Float, dx: Float, dy: Float) {
                drawLine(C.T1, Offset(x, y), Offset(x + dx * arm, y), strokeWidth = stroke)
                drawLine(C.T1, Offset(x, y), Offset(x, y + dy * arm), strokeWidth = stroke)
            }
            corner(left, top, 1f, 1f)
            corner(right, top, -1f, 1f)
            corner(left, bottom, 1f, -1f)
            corner(right, bottom, -1f, -1f)
        }
        notice?.let {
            Text(it, fontSize = 12.sp, color = C.Err, modifier = Modifier.padding(top = 14.dp))
        }
    }
}

/** CameraX 预览 + QR 分析（旋转/解码在 net.QrDecode，纯 JVM 可测）。绑定只做一次（factory 内）。 */
@Composable
private fun CameraPreview(onText: (String) -> Unit) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val executor = remember { Executors.newSingleThreadExecutor() }
    DisposableEffect(Unit) {
        onDispose { executor.shutdown() }
    }
    AndroidView(
        modifier = Modifier.fillMaxSize(),
        factory = { ctx ->
            PreviewView(ctx).also { view ->
                val future = ProcessCameraProvider.getInstance(ctx)
                future.addListener({
                    val provider = future.get()
                    val preview = Preview.Builder().build()
                        .also { it.setSurfaceProvider(view.surfaceProvider) }
                    val analysis = ImageAnalysis.Builder()
                        .setResolutionSelector(
                            ResolutionSelector.Builder()
                                .setResolutionStrategy(
                                    ResolutionStrategy(
                                        Size(1280, 720),
                                        ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER,
                                    ),
                                )
                                .build(),
                        )
                        .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                        .build()
                    analysis.setAnalyzer(executor, QrAnalyzer(onText))
                    provider.unbindAll()
                    provider.bindToLifecycle(lifecycleOwner, CameraSelector.DEFAULT_BACK_CAMERA, preview, analysis)
                }, ContextCompat.getMainExecutor(ctx))
            }
        },
    )
}

/** 帧分析：Y 平面提取 → 按 rotationDegrees 顺时针旋正 → zxing 解码。 */
private class QrAnalyzer(private val onText: (String) -> Unit) : ImageAnalysis.Analyzer {

    override fun analyze(image: ImageProxy) {
        try {
            val plane = image.planes.firstOrNull() ?: return
            val rowStride = plane.rowStride
            // 末行无 padding：buffer 只含 rowStride*(height-1)+width 字节，缺的尾部不参与解码
            val data = ByteArray(rowStride * image.height)
            plane.buffer.get(data, 0, plane.buffer.remaining())
            val y = YPlane(data, image.width, image.height, rowStride)
            QrDecode.decode(QrDecode.rotateCw(y, image.imageInfo.rotationDegrees))?.let(onText)
        } finally {
            image.close()
        }
    }
}
