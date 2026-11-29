function layout() {
    return {
        name: "Partial",
        getFrameAssignments: (windows, screenFrame) => {
            return {
                [windows[0].id]: screenFrame,
                [windows[1].id]: null
            };
        }
    };
}
