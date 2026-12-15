// The Synced grid's WaterFlowSections, kept in step with what the grid draws
// (see FilesMedia.flowSectionPlan). A grid is handed the same object for its
// whole life; only the sections that changed are written to it. A WaterFlow
// reads only the changes made since it last looked, so when the grid goes
// (list view, empty state, another layout) reset() starts a new object and the
// next grid gets every section.
import { FlowSectionPlan, changedSections } from '../synced/FilesMedia';

export class FlowSectionsKeeper {
  private sections: WaterFlowSections = new WaterFlowSections();
  private applied: FlowSectionPlan[] = [];
  private gapVp: number;

  constructor(gapVp: number) {
    this.gapVp = gapVp;
  }

  // Makes the sections say `plan`. Called where the grid is built, in the
  // same pass that changes its FlowItems, so the counts never disagree with
  // the items for a layout.
  apply(plan: FlowSectionPlan[]): WaterFlowSections {
    const changed: number[] | null = changedSections(this.applied, plan);
    if (changed === null) {
      this.sections.splice(0, this.sections.length(),
        plan.map((p: FlowSectionPlan, index: number) => this.optionsFor(p, index === plan.length - 1)));
    } else {
      for (const index of changed) this.sections.update(index, this.optionsFor(plan[index], index === plan.length - 1));
    }
    this.applied = plan;
    return this.sections;
  }

  reset(): void {
    this.sections = new WaterFlowSections();
    this.applied = [];
  }

  // A section is apart from the next by the same gap as its rows.
  private optionsFor(plan: FlowSectionPlan, last: boolean): SectionOptions {
    const options: SectionOptions = {
      itemsCount: plan.itemsCount,
      crossCount: plan.crossCount,
      columnsGap: this.gapVp,
      rowsGap: this.gapVp,
      margin: { bottom: last ? 0 : this.gapVp },
    };
    return options;
  }
}
