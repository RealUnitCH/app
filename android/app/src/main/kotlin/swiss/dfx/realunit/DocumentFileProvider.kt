package swiss.realunit.app

import androidx.core.content.FileProvider

// Own provider class, so its manifest entry cannot merge with a FileProvider
// that a library declares.
class DocumentFileProvider : FileProvider(R.xml.document_paths)
