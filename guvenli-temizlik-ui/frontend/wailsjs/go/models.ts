export namespace main {
	
	export class BloatSpot {
	    path: string;
	    label: string;
	    hint: string;
	    step: string;
	    bytes: number;
	    status: string;
	    note: string;
	    trend?: number[];
	    growthPerDayBytes?: number;
	    forecast30dBytes?: number;
	    forecastLo30dBytes?: number;
	    forecastHi30dBytes?: number;
	
	    static createFrom(source: any = {}) {
	        return new BloatSpot(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.path = source["path"];
	        this.label = source["label"];
	        this.hint = source["hint"];
	        this.step = source["step"];
	        this.bytes = source["bytes"];
	        this.status = source["status"];
	        this.note = source["note"];
	        this.trend = source["trend"];
        this.growthPerDayBytes = source["growthPerDayBytes"];
        this.forecast30dBytes = source["forecast30dBytes"];
        this.forecastLo30dBytes = source["forecastLo30dBytes"];
        this.forecastHi30dBytes = source["forecastHi30dBytes"];
	    }
	}
	export class FolderExclusion {
	    path: string;
	    source: string;
	    when: string;

	    static createFrom(source: any = {}) {
	        return new FolderExclusion(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.path = source["path"];
	        this.source = source["source"];
	        this.when = source["when"];
	    }
	}
	export class TrialRecord {
	    when: string;
	    expectedBytes: number;
	    actualBytes: number;
	    verdict: string;

	    static createFrom(source: any = {}) {
	        return new TrialRecord(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.when = source["when"];
	        this.expectedBytes = source["expectedBytes"];
	        this.actualBytes = source["actualBytes"];
	        this.verdict = source["verdict"];
	    }
	}
	export class StepArea {
	    id: string;
	    state: string;
	    channel: string;
	    lastCode: string;
	    lastStatus: string;
	    lastWhen: string;

	    static createFrom(source: any = {}) {
	        return new StepArea(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.state = source["state"];
	        this.channel = source["channel"];
	        this.lastCode = source["lastCode"];
	        this.lastStatus = source["lastStatus"];
	        this.lastWhen = source["lastWhen"];
	    }
	}
	export class AreaEvent {
	    when: string;
	    stepId: string;
	    channel: string;
	    code: string;

	    static createFrom(source: any = {}) {
	        return new AreaEvent(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.when = source["when"];
	        this.stepId = source["stepId"];
	        this.channel = source["channel"];
	        this.code = source["code"];
	    }
	}
	export class DecisionAreaInfo {
	    total: number;
	    selectable: number;
	    closedAcceptance: number;
	    unavailableMaterial: number;
	    unknown: number;
	    steps: StepArea[];
	    events: AreaEvent[];

	    static createFrom(source: any = {}) {
	        return new DecisionAreaInfo(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.total = source["total"];
	        this.selectable = source["selectable"];
	        this.closedAcceptance = source["closedAcceptance"];
	        this.unavailableMaterial = source["unavailableMaterial"];
	        this.unknown = source["unknown"];
	        this.steps = source["steps"] != null ? source["steps"].map((s: any) => StepArea.createFrom(s)) : [];
	        this.events = source["events"] != null ? source["events"].map((s: any) => AreaEvent.createFrom(s)) : [];
	    }
	}
	export class CategoryInfo {
	    id: string;
	    label: string;
	
	    static createFrom(source: any = {}) {
	        return new CategoryInfo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.label = source["label"];
	    }
	}
	export class DiskInfo {
	    path: string;
	    totalBytes: number;
	    usedBytes: number;
	    availableBytes: number;
	
	    static createFrom(source: any = {}) {
	        return new DiskInfo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.path = source["path"];
	        this.totalBytes = source["totalBytes"];
	        this.usedBytes = source["usedBytes"];
	        this.availableBytes = source["availableBytes"];
	    }
	}
	export class DoctorFinding {
	    level: string;
	    text: string;
	
	    static createFrom(source: any = {}) {
	        return new DoctorFinding(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.level = source["level"];
	        this.text = source["text"];
	    }
	}
	export class InventoryBrowseEntry {
	    name: string;
	    path: string;
	    isDir: boolean;
	    isSymlink: boolean;
	    sizeBytes: number;
	    sizeComplete: boolean;
	
	    static createFrom(source: any = {}) {
	        return new InventoryBrowseEntry(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.name = source["name"];
	        this.path = source["path"];
	        this.isDir = source["isDir"];
	        this.isSymlink = source["isSymlink"];
	        this.sizeBytes = source["sizeBytes"];
	        this.sizeComplete = source["sizeComplete"];
	    }
	}
	export class InventoryShortcut {
	    id: string;
	    label: string;
	    path: string;

	    static createFrom(source: any = {}) {
	        return new InventoryShortcut(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.label = source["label"];
	        this.path = source["path"];
	    }
	}
	export class InventoryBrowseInfo {
	    path: string;
	    entries: InventoryBrowseEntry[];
	    truncated: boolean;
	    warnings: string[];

	    static createFrom(source: any = {}) {
	        return new InventoryBrowseInfo(source);
	    }

	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.path = source["path"];
	        this.entries = this.convertValues(source["entries"], InventoryBrowseEntry);
	        this.truncated = source["truncated"];
	        this.warnings = source["warnings"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class InventoryChanges {
	    hasPrevious: boolean;
	    deltaDiskBytes?: number;
	    newCount: number;
	    disappearedCount: number;
	    movedCount: number;
	    grownCount: number;
	    shrunkCount: number;
	    unchangedCount: number;
	
	    static createFrom(source: any = {}) {
	        return new InventoryChanges(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.hasPrevious = source["hasPrevious"];
	        this.deltaDiskBytes = source["deltaDiskBytes"];
	        this.newCount = source["newCount"];
	        this.disappearedCount = source["disappearedCount"];
	        this.movedCount = source["movedCount"];
	        this.grownCount = source["grownCount"];
	        this.shrunkCount = source["shrunkCount"];
	        this.unchangedCount = source["unchangedCount"];
	    }
	}
	export class InventoryDir {
	    path: string;
	    diskBytes: number;
	    bytes: number;
	    count: number;
	    deltaDiskBytes?: number;
	    prevDiskBytes: number;
	
	    static createFrom(source: any = {}) {
	        return new InventoryDir(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.path = source["path"];
	        this.diskBytes = source["diskBytes"];
	        this.bytes = source["bytes"];
	        this.count = source["count"];
	        this.deltaDiskBytes = source["deltaDiskBytes"];
	        this.prevDiskBytes = source["prevDiskBytes"];
	    }
	}
	export class InventoryFS {
	    totalBytes: number;
	    availableBytes: number;
	    usedBytes: number;
	
	    static createFrom(source: any = {}) {
	        return new InventoryFS(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.totalBytes = source["totalBytes"];
	        this.availableBytes = source["availableBytes"];
	        this.usedBytes = source["usedBytes"];
	    }
	}
	export class InventoryFile {
	    path: string;
	    bytes: number;
	    diskBytes: number;
	    ageDays: number;
	    category: string;
	    labels: string[];
	    deltaDiskBytes?: number;
	
	    static createFrom(source: any = {}) {
	        return new InventoryFile(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.path = source["path"];
	        this.bytes = source["bytes"];
	        this.diskBytes = source["diskBytes"];
	        this.ageDays = source["ageDays"];
	        this.category = source["category"];
	        this.labels = source["labels"];
	        this.deltaDiskBytes = source["deltaDiskBytes"];
	    }
	}
	export class InventoryGrowFile {
	    path: string;
	    deltaDiskBytes: number;
	    diskBytes: number;
	    oldDiskBytes: number;
	
	    static createFrom(source: any = {}) {
	        return new InventoryGrowFile(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.path = source["path"];
	        this.deltaDiskBytes = source["deltaDiskBytes"];
	        this.diskBytes = source["diskBytes"];
	        this.oldDiskBytes = source["oldDiskBytes"];
	    }
	}
	export class InventoryOpenDeleted {
	    path: string;
	    sizeBytes: number;
	    pid: string;
	    command: string;
	
	    static createFrom(source: any = {}) {
	        return new InventoryOpenDeleted(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.path = source["path"];
	        this.sizeBytes = source["sizeBytes"];
	        this.pid = source["pid"];
	        this.command = source["command"];
	    }
	}
	export class InventoryPoint {
	    createdEpoch: number;
	    totalDiskBytes: number;
	    complete: boolean;
	
	    static createFrom(source: any = {}) {
	        return new InventoryPoint(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.createdEpoch = source["createdEpoch"];
	        this.totalDiskBytes = source["totalDiskBytes"];
	        this.complete = source["complete"];
	    }
	}
	export class InventoryInfo {
	    complete: boolean;
	    previousSnapshot: boolean;
	    trackedFiles: number;
	    totalDiskBytes: number;
	    totalApparentBytes: number;
	    dirs: InventoryDir[];
	    topFiles: InventoryFile[];
	    growing: InventoryGrowFile[];
	    changes: InventoryChanges;
	    history: InventoryPoint[];
	    filesystem?: InventoryFS;
	    openDeleted: InventoryOpenDeleted[];
	    openDeletedBytes: number;
	    output: string;
	
	    static createFrom(source: any = {}) {
	        return new InventoryInfo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.complete = source["complete"];
	        this.previousSnapshot = source["previousSnapshot"];
	        this.trackedFiles = source["trackedFiles"];
	        this.totalDiskBytes = source["totalDiskBytes"];
	        this.totalApparentBytes = source["totalApparentBytes"];
	        this.dirs = this.convertValues(source["dirs"], InventoryDir);
	        this.topFiles = this.convertValues(source["topFiles"], InventoryFile);
	        this.growing = this.convertValues(source["growing"], InventoryGrowFile);
	        this.changes = this.convertValues(source["changes"], InventoryChanges);
	        this.history = this.convertValues(source["history"], InventoryPoint);
	        this.filesystem = this.convertValues(source["filesystem"], InventoryFS);
	        this.openDeleted = this.convertValues(source["openDeleted"], InventoryOpenDeleted);
	        this.openDeletedBytes = source["openDeletedBytes"];
	        this.output = source["output"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	
	export class KesifAyarlari {
	    alertBytes: number;
	    alertPct: number;
	    envOverride: boolean;
	    configPath: string;
	
	    static createFrom(source: any = {}) {
	        return new KesifAyarlari(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.alertBytes = source["alertBytes"];
	        this.alertPct = source["alertPct"];
	        this.envOverride = source["envOverride"];
	        this.configPath = source["configPath"];
	    }
	}
	export class PackageItem {
	    name: string;
	    version: string;
	    arch: string;
	    sizeBytes: number;
	    manual: boolean;
	    origin: string;
	    app: string;
	    latest: boolean;
	
	    static createFrom(source: any = {}) {
	        return new PackageItem(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.name = source["name"];
	        this.version = source["version"];
	        this.arch = source["arch"];
	        this.sizeBytes = source["sizeBytes"];
	        this.manual = source["manual"];
	        this.origin = source["origin"];
	        this.app = source["app"];
	        this.latest = source["latest"];
	    }
	}
	export class PackageGroups {
	    local: PackageItem[];
	    thirdParty: PackageItem[];
	    residual: PackageItem[];
	    snap: PackageItem[];
	    flatpak: PackageItem[];
	    appImage: PackageItem[];
	
	    static createFrom(source: any = {}) {
	        return new PackageGroups(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.local = this.convertValues(source["local"], PackageItem);
	        this.thirdParty = this.convertValues(source["thirdParty"], PackageItem);
	        this.residual = this.convertValues(source["residual"], PackageItem);
	        this.snap = this.convertValues(source["snap"], PackageItem);
	        this.flatpak = this.convertValues(source["flatpak"], PackageItem);
	        this.appImage = this.convertValues(source["appImage"], PackageItem);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class PlanPart {
	    id: string;
	    count: number;
	    bytes: number;
	    paths: string[];
	    signals: string[];
	
	    static createFrom(source: any = {}) {
	        return new PlanPart(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.count = source["count"];
	        this.bytes = source["bytes"];
	        this.paths = source["paths"];
	        this.signals = source["signals"];
	    }
	}
	export class PlanInfo {
	    fileCount: number;
	    totalBytes: number;
	    missing: number;
	    steps: PlanPart[];
	    output: string;
	    status: string;
	    runs: number;
	    lastRun: string;
	    deleted: number;
	    stale: number;
	    skipped: number;
	    failed: number;
	    diffAdded: number;
	    diffAddedBytes: number;
	    diffRemoved: number;
	    diffRemovedBytes: number;
	    diffChanged: number;
	    diffPrevCreated: string;
	    journalPath: string;
	    journalStatus: string;
	    journalText: string;
	
	    static createFrom(source: any = {}) {
	        return new PlanInfo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.fileCount = source["fileCount"];
	        this.totalBytes = source["totalBytes"];
	        this.missing = source["missing"];
	        this.steps = this.convertValues(source["steps"], PlanPart);
	        this.output = source["output"];
	        this.status = source["status"];
	        this.runs = source["runs"];
	        this.lastRun = source["lastRun"];
	        this.deleted = source["deleted"];
	        this.stale = source["stale"];
	        this.skipped = source["skipped"];
	        this.failed = source["failed"];
	        this.diffAdded = source["diffAdded"];
	        this.diffAddedBytes = source["diffAddedBytes"];
	        this.diffRemoved = source["diffRemoved"];
	        this.diffRemovedBytes = source["diffRemovedBytes"];
	        this.diffChanged = source["diffChanged"];
	        this.diffPrevCreated = source["diffPrevCreated"];
	        this.journalPath = source["journalPath"];
	        this.journalStatus = source["journalStatus"];
	        this.journalText = source["journalText"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	
	export class RememberedInventory {
	    hasPrevious: boolean;
	    createdEpoch: number;
	    complete: boolean;
	    trackedFiles: number;
	    totalDiskBytes: number;
	    totalApparentBytes: number;
	    filesystem?: InventoryFS;
	    dirs: InventoryDir[];
	    hasEarlierRecord: boolean;
	    prevCreatedEpoch: number;
	    prevTrackedFiles: number;
	    prevTotalDiskBytes: number;
	
	    static createFrom(source: any = {}) {
	        return new RememberedInventory(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.hasPrevious = source["hasPrevious"];
	        this.createdEpoch = source["createdEpoch"];
	        this.complete = source["complete"];
	        this.trackedFiles = source["trackedFiles"];
	        this.totalDiskBytes = source["totalDiskBytes"];
	        this.totalApparentBytes = source["totalApparentBytes"];
	        this.filesystem = this.convertValues(source["filesystem"], InventoryFS);
	        this.dirs = this.convertValues(source["dirs"], InventoryDir);
	        this.hasEarlierRecord = source["hasEarlierRecord"];
	        this.prevCreatedEpoch = source["prevCreatedEpoch"];
	        this.prevTrackedFiles = source["prevTrackedFiles"];
	        this.prevTotalDiskBytes = source["prevTotalDiskBytes"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ScanInfo {
	    spots: BloatSpot[];
	    totalBytes: number;
	    output: string;
	    at?: number;
	    extraScanPartial?: boolean;
	    prevSpots: BloatSpot[];
	    prevAt: number;
	
	    static createFrom(source: any = {}) {
	        return new ScanInfo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.spots = this.convertValues(source["spots"], BloatSpot);
	        this.totalBytes = source["totalBytes"];
	        this.output = source["output"];
	        this.at = source["at"];
	        this.extraScanPartial = source["extraScanPartial"];
	        this.prevSpots = this.convertValues(source["prevSpots"], BloatSpot);
	        this.prevAt = source["prevAt"];
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class ScheduledTask {
	    id: string;
	    label: string;
	    timerInstalled: boolean;
	    serviceInstalled: boolean;
	    enabled: boolean;
	    active: boolean;
	    serviceActive: boolean;
	    result: string;
	    exitStatus: number;
	    startTimestamp: string;
	    exitTimestamp: string;
	    nextElapseTimestamp: string;
	    failureDetail: string;
	
	    static createFrom(source: any = {}) {
	        return new ScheduledTask(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.label = source["label"];
	        this.timerInstalled = source["timerInstalled"];
	        this.serviceInstalled = source["serviceInstalled"];
	        this.enabled = source["enabled"];
	        this.active = source["active"];
	        this.serviceActive = source["serviceActive"];
	        this.result = source["result"];
	        this.exitStatus = source["exitStatus"];
	        this.startTimestamp = source["startTimestamp"];
	        this.exitTimestamp = source["exitTimestamp"];
	        this.nextElapseTimestamp = source["nextElapseTimestamp"];
	        this.failureDetail = source["failureDetail"];
	    }
	}
	export class ScheduledTasks {
	    available: boolean;
	    message: string;
	    tasks: ScheduledTask[];
	
	    static createFrom(source: any = {}) {
	        return new ScheduledTasks(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.available = source["available"];
	        this.message = source["message"];
	        this.tasks = this.convertValues(source["tasks"], ScheduledTask);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class StepInfo {
	    id: string;
	    label: string;
	    semantics: string;
	    lastStatus: string;
	    lastWhen: string;
	    lastDetail: string;
	    disabled: boolean;
	    decisionAgeDays: number;
	    decisionReason: number;
	    potentialBytes: number;
	    potentialPartial: boolean;
	    conditionChanged: boolean;
	    lockVerdict: string;
	    lockMissing: string[];
	
	    static createFrom(source: any = {}) {
	        return new StepInfo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.label = source["label"];
	        this.semantics = source["semantics"];
	        this.lastStatus = source["lastStatus"];
	        this.lastWhen = source["lastWhen"];
	        this.lastDetail = source["lastDetail"];
        this.disabled = source["disabled"];
        this.decisionAgeDays = source["decisionAgeDays"];
        this.decisionReason = source["decisionReason"];
        this.potentialBytes = source["potentialBytes"];
        this.potentialPartial = source["potentialPartial"];
        this.conditionChanged = source["conditionChanged"];
        this.lockVerdict = source["lockVerdict"];
        this.lockMissing = source["lockMissing"];
	    }
	}
	export class SystemProfile {
	    hostname: string;
	    os: string;
	    kernel: string;
	    cpu: string;
	    cores: number;
	    ramTotalBytes: number;
	    ramAvailableBytes: number;
	    homePath: string;
	    disks: DiskInfo[];
	
	    static createFrom(source: any = {}) {
	        return new SystemProfile(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.hostname = source["hostname"];
	        this.os = source["os"];
	        this.kernel = source["kernel"];
	        this.cpu = source["cpu"];
	        this.cores = source["cores"];
	        this.ramTotalBytes = source["ramTotalBytes"];
	        this.ramAvailableBytes = source["ramAvailableBytes"];
	        this.homePath = source["homePath"];
	        this.disks = this.convertValues(source["disks"], DiskInfo);
	    }
	
		convertValues(a: any, classs: any, asMap: boolean = false): any {
		    if (!a) {
		        return a;
		    }
		    if (a.slice && a.map) {
		        return (a as any[]).map(elem => this.convertValues(elem, classs));
		    } else if ("object" === typeof a) {
		        if (asMap) {
		            for (const key of Object.keys(a)) {
		                a[key] = new classs(a[key]);
		            }
		            return a;
		        }
		        return new classs(a);
		    }
		    return a;
		}
	}
	export class TrashStatusInfo {
	    root: string;
	    totalText: string;
	    totalBytes: number;
	    sessions: number;
	    oldestName: string;
	    oldestAgeDays: number;
	    oldestDate: string;
	    retentionDays: number;
	    maxBytesText: string;
	    maxSessionsText: string;
	    nextPrune: string;
	    reclaimText: string;
	    emptyCommand: string;
	
	    static createFrom(source: any = {}) {
	        return new TrashStatusInfo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.root = source["root"];
	        this.totalText = source["totalText"];
	        this.totalBytes = source["totalBytes"];
	        this.sessions = source["sessions"];
	        this.oldestName = source["oldestName"];
	        this.oldestAgeDays = source["oldestAgeDays"];
	        this.oldestDate = source["oldestDate"];
	        this.retentionDays = source["retentionDays"];
	        this.maxBytesText = source["maxBytesText"];
	        this.maxSessionsText = source["maxSessionsText"];
	        this.nextPrune = source["nextPrune"];
	        this.reclaimText = source["reclaimText"];
	        this.emptyCommand = source["emptyCommand"];
	    }
	}

}

