# Inventário de componentes iOS

Inventário por responsabilidade dos arquivos Swift de `Momentra/`. Um arquivo pode conter mais de um componente; a classificação é uma referência de navegação, não uma medição de desempenho nem prova de teste visual.

## Padrões compartilhados

- `GalleryFilmstrip` atende mapa e visualizadores. `GalleryFilmstripTimeline` ordena por data e mapeia as posições fora da atualização de rolagem.
- `GalleryMotion` reúne cálculos de direção, enquadramento e limites de zoom. `CameraHoldButtonStyle` distingue pressão e toque nos botões de perfil e miniatura.
- Mapas: `PhotomarkMapStylePicker` e `PhotomarkMapSearchButton` são usados nas três telas com mapa; cada tela mantém suas próprias ações de localização.
- `GalleryControlSurface` oferece Liquid Glass nativo no iOS 26 e material do sistema nas versões anteriores. O contraste aumentado e a transparência reduzida têm tratamento opaco.
- Grade e seleção: `GalleryGrid` e `GallerySelectionRange` atendem as galerias; o arraste externo é habilitado na galeria unificada.
- Compartilhamento: `GalleryShareBatch` prepara arquivos; progresso é apresentado por `GalleryShareProgressOverlay`.
- Miniaturas têm provedores distintos para armazenamento local, Fotos e nuvem; sua unificação requer preservar carregamento, cache e permissões específicos de cada origem.
- A busca textual direta não encontrou chamadas a `DevicePhotoGallery`, `CloudArchiveGallery` ou `CloudPhotoGallery` como telas. `GalleryQuickShare` ainda tem chamadas em duas dessas telas. Verifique os pontos de entrada e as referências indiretas antes de qualquer remoção.
- `SessionClipboardCoordinator` permanece no código histórico, mas o fluxo da câmera não o instancia nem o aciona ao ir para segundo plano.

## Arquivos por área

### Carimbos, perfis e renderização

- `Momentra/PhotoProfileIndex.swift`
- `Momentra/ProfileLogoStore.swift`
- `Momentra/SeparateLiveStamp.swift`
- `Momentra/StampLayout.swift`
- `Momentra/StampLayoutEditor.swift`
- `Momentra/StampProfilesStore.swift`
- `Momentra/StampRenderer.swift`
- `Momentra/VideoStampRenderer.swift`

### Conta, planos e organizações

- `Momentra/AppWelcomeGate.swift`
- `Momentra/BusinessAPIClient.swift`
- `Momentra/BusinessAccountView.swift`
- `Momentra/BusinessArchiveDelivery.swift`
- `Momentra/BusinessArchiveJournal.swift`
- `Momentra/BusinessGalleryScope.swift`
- `Momentra/BusinessGoogleDriveView.swift`
- `Momentra/BusinessGoogleOAuth.swift`
- `Momentra/BusinessIdentity.swift`
- `Momentra/BusinessInvitationRouter.swift`
- `Momentra/BusinessInvitationView.swift`
- `Momentra/BusinessLegacyCloudStage.swift`
- `Momentra/BusinessLegacyImportCoordinator.swift`
- `Momentra/BusinessLegacyLocalImport.swift`
- `Momentra/BusinessMemberOneDriveView.swift`
- `Momentra/BusinessMembersView.swift`
- `Momentra/BusinessOneDriveView.swift`
- `Momentra/BusinessOrganization.swift`
- `Momentra/BusinessOrganizationEmailView.swift`
- `Momentra/BusinessOrganizationSettingsView.swift`
- `Momentra/BusinessOrganizationsView.swift`
- `Momentra/BusinessPlansView.swift`
- `Momentra/BusinessProfileSync.swift`
- `Momentra/BusinessProfileTransfer.swift`
- `Momentra/BusinessPublishProfileView.swift`
- `Momentra/BusinessSignInView.swift`
- `Momentra/BusinessTeamPhotosView.swift`
- `Momentra/NativeGoogleAuth.swift`
- `Momentra/OnboardingFlowViews.swift`
- `Momentra/StorageProviderPicker.swift`

### Câmera e captura

- `Momentra/CameraHoldButtonStyle.swift`
- `Momentra/CameraPreview.swift`
- `Momentra/CameraProfileControls.swift`
- `Momentra/CameraScreen.swift`
- `Momentra/CameraService.swift`
- `Momentra/CameraStylePreviewFixture.swift`
- `Momentra/CameraStylePreviewRenderer.swift`
- `Momentra/CameraZoomStrip.swift`
- `Momentra/CaptureMotion.swift`
- `Momentra/FlashCycle.swift`
- `Momentra/LiveQR.swift`
- `Momentra/LockedCaptureImporter.swift`
- `Momentra/LockedCaptureMetadata.swift`
- `Momentra/MomentraCaptureIntent.swift`
- `Momentra/PhotoAspectPanel.swift`
- `Momentra/PhotoResolution.swift`
- `Momentra/PhotoStylesView.swift`
- `Momentra/ZoomDialBackdrop.swift`
- `Momentra/ZoomDialView.swift`
- `Momentra/ZoomScale.swift`

### Edição, leitura e exportação

- `Momentra/LiveRecognition.swift`
- `Momentra/MomentraPhotoEditor.swift`
- `Momentra/PhotoEditRenderer.swift`
- `Momentra/ShareDownloadProgress.swift`

### Galeria, visualização e compartilhamento

- `Momentra/CloudPhotoGallery.swift`
- `Momentra/CloudPhotoPage.swift`
- `Momentra/DevicePhotoGallery.swift`
- `Momentra/GalleryActivitySheet.swift`
- `Momentra/GalleryCapacityCache.swift`
- `Momentra/GalleryCaptureRead.swift`
- `Momentra/GalleryContentSearch.swift`
- `Momentra/GalleryControlSurface.swift`
- `Momentra/GalleryDateFilter.swift`
- `Momentra/GalleryDetailControls.swift`
- `Momentra/GalleryGrid.swift`
- `Momentra/GalleryItem.swift`
- `Momentra/GalleryMotion.swift`
- `Momentra/GalleryOpenedPhoto.swift`
- `Momentra/GalleryOwnerArchive.swift`
- `Momentra/GalleryPhotoActions.swift`
- `Momentra/GalleryPhotoInformation.swift`
- `Momentra/GalleryPhotoMetadata.swift`
- `Momentra/GalleryPhotoSearchActions.swift`
- `Momentra/GalleryPhotoViewport.swift`
- `Momentra/GalleryPreviewQueue.swift`
- `Momentra/GalleryProfileVisibility.swift`
- `Momentra/GalleryQuickShare.swift`
- `Momentra/GallerySelectionControls.swift`
- `Momentra/GalleryStorageBadges.swift`
- `Momentra/GalleryStorageSummary.swift`
- `Momentra/GalleryThumbnailCache.swift`
- `Momentra/GalleryUploadFilter.swift`
- `Momentra/GalleryVideoStampEditor.swift`
- `Momentra/GalleryVisualInspector.swift`
- `Momentra/GalleryVisualVocabulary.swift`
- `Momentra/MomentraGalleryDetail.swift`
- `Momentra/OriginalsView.swift`
- `Momentra/PickedCloudPhotoView.swift`
- `Momentra/SharedPhotoCatalog.swift`
- `Momentra/SharedPhotoCatalogBuilder.swift`
- `Momentra/SharedPhotoImport.swift`
- `Momentra/SharedPhotoIntake.swift`
- `Momentra/SharedPhotoReviewView.swift`
- `Momentra/UnifiedGallery.swift`

### Infraestrutura e outros

- `Momentra/MomentraApp.swift`

### Interface, opções e atualização

- `Momentra/AppIconPicker.swift`
- `Momentra/DirectUpdateAccess.swift`
- `Momentra/DirectionalSwitchStyle.swift`
- `Momentra/HapticSettings.swift`
- `Momentra/MomentraSupportPanel.swift`
- `Momentra/MomentraWordmark.swift`
- `Momentra/PhotomarkDiagnostics.swift`
- `Momentra/SessionClipboardCoordinator.swift`
- `Momentra/SettingsImport.swift`
- `Momentra/SlidingCapsule.swift`
- `Momentra/StorageCacheSettings.swift`
- `Momentra/UpdateService.swift`

### Mapas, localização e pesquisa de lugares

- `Momentra/CameraSearchableMap.swift`
- `Momentra/GalleryCaptureMap.swift`
- `Momentra/GalleryMapIndex.swift`
- `Momentra/ProfileLocationRules.swift`
- `Momentra/StampLocationQR.swift`
- `Momentra/StampMapOptionsPopup.swift`
- `Momentra/StampMapPreview.swift`

### Nuvem, arquivos e sincronização

- `Momentra/CloudArchiveAccounts.swift`
- `Momentra/CloudArchiveDelivery.swift`
- `Momentra/CloudArchiveFilename.swift`
- `Momentra/CloudArchiveGallery.swift`
- `Momentra/CloudArchiveJournal.swift`
- `Momentra/CloudArchiveOAuth.swift`
- `Momentra/CloudBackgroundScheduler.swift`
- `Momentra/CloudCaptureCleanup.swift`
- `Momentra/CloudCaptureQueue.swift`
- `Momentra/CloudCaptureStager.swift`
- `Momentra/CloudDeliveryPlan.swift`
- `Momentra/CloudFileFingerprint.swift`
- `Momentra/CloudGalleryCatalog.swift`
- `Momentra/CloudNetworkMonitor.swift`
- `Momentra/CloudOfflinePreviews.swift`
- `Momentra/CloudPairUploadCoordinator.swift`
- `Momentra/CloudStorageIdentity.swift`
- `Momentra/CloudStoragePreference.swift`
- `Momentra/CloudSyncOverview.swift`
- `Momentra/CloudThumbnailCache.swift`
- `Momentra/CloudUploadProgress.swift`
- `Momentra/GalleryCloudMigration.swift`
- `Momentra/GalleryMigrationSheet.swift`
- `Momentra/GalleryOfflineStore.swift`
- `Momentra/GalleryOriginalStore.swift`
- `Momentra/GalleryStorageBatch.swift`
- `Momentra/GalleryStorageSheet.swift`
- `Momentra/GoogleDriveArchive.swift`
- `Momentra/GoogleMomentraAlbum.swift`
- `Momentra/GooglePhotoPicker.swift`
- `Momentra/GooglePhotosManager.swift`
- `Momentra/GooglePhotosUpload.swift`
- `Momentra/GooglePickerFlow.swift`
- `Momentra/OneDriveArchive.swift`
- `Momentra/ProcessedFileStore.swift`

### Sensores, endereço e clima

- `Momentra/AddressPreviewService.swift`
- `Momentra/ForecastClient.swift`
- `Momentra/ForecastModel.swift`
- `Momentra/ForecastService.swift`
- `Momentra/LocationService.swift`
- `Momentra/PressureService.swift`

## Extensões

- `MomentraCameraControl/MomentraCameraControl.swift` expõe o comando explícito de câmera.
- `MomentraCaptureExtension/LockedCameraModel.swift`, `MomentraCaptureExtension/LockedLocation.swift` e `MomentraCaptureExtension/MomentraCaptureExtension.swift` cuidam da captura com a tela bloqueada.
- `PhotomarkPhotoAction/PhotoActionViewController.swift` pertence a um alvo separado. O aplicativo distribuído incorpora somente as duas extensões anteriores.

## Verificação

A compilação, os testes, a aparência e os gestos devem ser verificados na revisão efetivamente publicada. O inventário não substitui testes em iPhone nem a medição de desempenho antes/depois.
