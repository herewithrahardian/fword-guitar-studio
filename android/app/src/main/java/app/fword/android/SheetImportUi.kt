package app.fword.android

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp

/** Opens the system file picker for sheet music; any file can be picked, unsupported ones get an explanation. */
@Composable
fun rememberSheetPicker(vm: AppViewModel): () -> Unit {
    val context = LocalContext.current
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) vm.readSheet(context, uri)
    }
    return { launcher.launch(arrayOf("*/*")) }
}

/** Part picker, progress and errors of a sheet import (shown on top of any screen). */
@Composable
fun SheetImportDialogs(vm: AppViewModel) {
    vm.pendingSheet?.let { p ->
        val doc = p.document
        AlertDialog(onDismissRequest = { vm.pendingSheet = null },
            title = { Text("Which part should open?") },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState()).testTag("partPicker"), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text("“${doc.title ?: p.fileName ?: "This file"}” has several parts. F WORD edits one guitar line.")
                    doc.parts.filter { it.noteCount > 0 }.forEach { part ->
                        var label = "${part.name} · ${part.noteCount} notes"
                        if (part.hasTab) label += " · TAB"
                        if (part.id == doc.recommendedPartID) label += " (suggested)"
                        TextButton({ vm.importSheet(p.data, p.fileName, part.id) }, Modifier.fillMaxWidth()) { Text(label) }
                    }
                }
            },
            confirmButton = {}, dismissButton = { TextButton({ vm.pendingSheet = null }) { Text("Cancel") } })
    }
    vm.sheetError?.let { e ->
        AlertDialog(onDismissRequest = { vm.sheetError = null }, title = { Text("Import sheet") }, text = { Text(e) },
            confirmButton = { TextButton({ vm.sheetError = null }) { Text("OK") } })
    }
    if (vm.readingSheet) {
        AlertDialog(onDismissRequest = {}, confirmButton = {}, title = { Text("Reading sheet…") }, text = { CircularProgressIndicator() })
    }
}
