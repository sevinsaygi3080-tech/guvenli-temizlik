export namespace main {
	
	export class BloatSpot {
	    path: string;
	    label: string;
	    hint: string;
	    step: string;
	    bytes: number;
	    status: string;
	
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
	export class PlanPart {
	    id: string;
	    count: number;
	    bytes: number;
	    paths: string[];
	
	    static createFrom(source: any = {}) {
	        return new PlanPart(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.count = source["count"];
	        this.bytes = source["bytes"];
	        this.paths = source["paths"];
	    }
	}
	export class PlanInfo {
	    fileCount: number;
	    totalBytes: number;
	    missing: number;
	    steps: PlanPart[];
	    output: string;
	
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
	
	    static createFrom(source: any = {}) {
	        return new ScanInfo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.spots = this.convertValues(source["spots"], BloatSpot);
	        this.totalBytes = source["totalBytes"];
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
	export class StepInfo {
	    id: string;
	    label: string;
	
	    static createFrom(source: any = {}) {
	        return new StepInfo(source);
	    }
	
	    constructor(source: any = {}) {
	        if ('string' === typeof source) source = JSON.parse(source);
	        this.id = source["id"];
	        this.label = source["label"];
	    }
	}

}

