import { RelayQuestionAnswer, RelayQuestionForm, RelayQuestionOption, RelayQuestionPrompt } from '../service/RelayQuestions';

@Component
export struct RelayQuestionCard {
  form: RelayQuestionForm = { id: '', sessionId: '', toolUseId: '', kind: 'AskUserQuestion',
    questions: [], createdAt: 0, accountEpoch: 0 };
  @Prop canInteract: boolean = false;
  @Prop sending: boolean = false;
  @Prop submitted: boolean = false;
  @Prop title: string = '';
  @Prop singleHint: string = '';
  @Prop multipleHint: string = '';
  @Prop submitLabel: string = '';
  @Prop submittedLabel: string = '';
  onSubmit: (answers: RelayQuestionAnswer[]) => void = (_answers: RelayQuestionAnswer[]): void => {};
  @State private answers: RelayQuestionAnswer[] = [];

  private selected(questionId: string, label: string): boolean {
    return this.answers.find((answer: RelayQuestionAnswer): boolean => answer.questionId === questionId)
      ?.options.includes(label) === true;
  }

  private choose(prompt: RelayQuestionPrompt, label: string): void {
    if (!this.canInteract || this.sending || this.submitted) return;
    const previous: string[] = this.answers.find((answer: RelayQuestionAnswer): boolean => answer.questionId === prompt.id)
      ?.options ?? [];
    const options: string[] = !prompt.multiSelect ? [label] : previous.includes(label) ?
      previous.filter((item: string): boolean => item !== label) : previous.concat([label]);
    const next: RelayQuestionAnswer = { questionId: prompt.id, options };
    this.answers = this.answers.filter((answer: RelayQuestionAnswer): boolean => answer.questionId !== prompt.id).concat([next]);
  }

  private canSubmit(): boolean {
    return this.canInteract && !this.sending && !this.submitted && this.form.questions.length > 0 &&
      this.answers.filter((answer: RelayQuestionAnswer): boolean => answer.options.length > 0).length === this.form.questions.length;
  }

  @Builder
  private optionRow(prompt: RelayQuestionPrompt, option: RelayQuestionOption) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        Text(this.selected(prompt.id, option.label) ? '✓' : (prompt.multiSelect ? '□' : '○'))
          .width(20).fontSize(18).fontColor($r('app.color.textPrimary')).accessibilityLevel('no')
        Column({ space: 3 }) {
          Text(option.label).fontSize(15).fontColor($r('app.color.textPrimary')).width('100%')
          if (option.description.length > 0) {
            Text(option.description).fontSize(13).fontColor($r('app.color.textSecondary')).width('100%')
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
    }.width('100%').padding(10).borderRadius(10)
    .backgroundColor(this.selected(prompt.id, option.label) ? $r('app.color.chipBackground') : $r('app.color.inputBackground'))
    .accessibilitySelected(this.selected(prompt.id, option.label))
    .enabled(this.canInteract && !this.sending && !this.submitted)
    .onClick((): void => this.choose(prompt, option.label))
  }

  @Builder
  private question(prompt: RelayQuestionPrompt) {
    Column({ space: 7 }) {
      if (prompt.header.length > 0) {
        Text(prompt.header).fontSize(13).fontColor($r('app.color.textSecondary'))
      }
      Text(prompt.question).fontSize(16).fontColor($r('app.color.textPrimary')).fontWeight(FontWeight.Medium)
      Text(prompt.multiSelect ? this.multipleHint : this.singleHint).fontSize(12).fontColor($r('app.color.textSecondary'))
      ForEach(prompt.options, (option: RelayQuestionOption) => {
        this.optionRow(prompt, option)
      }, (option: RelayQuestionOption): string => option.label)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 12 }) {
      Text(this.title).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.textPrimary'))
      ForEach(this.form.questions, (prompt: RelayQuestionPrompt) => {
        this.question(prompt)
      }, (prompt: RelayQuestionPrompt): string => prompt.id)
      if (this.submitted) {
        Text(this.submittedLabel).fontSize(14).fontColor($r('app.color.textSecondary'))
      } else {
        Button(this.submitLabel).enabled(this.canSubmit()).width('100%').onClick((): void => {
          if (this.canSubmit()) this.onSubmit(this.answers);
        })
      }
    }.width('100%').padding(14).borderRadius(12).backgroundColor($r('app.color.card'))
    .alignItems(HorizontalAlign.Start)
  }
}
