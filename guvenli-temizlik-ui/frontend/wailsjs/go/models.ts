export namespace main {
	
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

