// Analysis settings for GW2 builds, applied after import and before auto-analysis.
// Run by src/reader/ghidra/analyze-build.ps1 as a headless -preScript.
// @category GW2BuffWatch

import ghidra.app.script.GhidraScript;

public class BwPreAnalysis extends GhidraScript {

    @Override
    protected void run() throws Exception {
        // "Create Address Tables" (a whole-program search for tables of pointers) runs out of memory on this
        // 40+ MB executable: with a 2 GB heap on 2026-12-07 and with 16 GB on 2026-12-12, both times inside that
        // analyzer. Switch tables are still recovered by "Decompiler Switch Analysis", and vtables with RTTI by the
        // RTTI analyzer. Tables in a specific region can be analysed later, on demand.
        setAnalysisOption(currentProgram, "Create Address Tables", "false");
        println("BwPreAnalysis: disabled the 'Create Address Tables' analyzer");
    }
}
