package com.simbaproduz.managerserver.runtime.diagnostics;

import java.nio.file.Path;

public final class ManagerServerDiagnostics {

    private ManagerServerDiagnostics() {
    }

    public static String refresh(String root) throws Exception {
        return ManagerIncidentEvidenceService.refresh(root);
    }

    public static String scan(String root, String environment, String labels)
            throws Exception {
        Path path = ManagerDiagnosticsService.requireZomboidRoot(root);
        return ManagerDiagnosticsService.scan(path, environment, labels);
    }

    public static String list(String root) throws Exception {
        Path path = ManagerDiagnosticsService.requireZomboidRoot(root);
        return ManagerDiagnosticsService.listSummary(path);
    }

    public static String read(String root, String name) throws Exception {
        Path path = ManagerDiagnosticsService.requireZomboidRoot(root);
        return ManagerDiagnosticsService.read(path, name);
    }

    public static String plain(String root, String session, String group,
                               String labels, String context) throws Exception {
        return ManagerIncidentEvidenceService.plainByGroup(root, session, group,
                labels, context);
    }

    public static String brief(String root, String session, String group,
                               String labels, String context) throws Exception {
        return ManagerIncidentEvidenceService.shortByGroup(root, session, group,
                labels, context);
    }
}
