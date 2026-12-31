
const names=['全部','薄荷晨光','纯净白','森屿'],paths=['M3 10L12 3L21 10V21H15V14H9V21H3Z','M3 7H21V21H3ZM9 7V3H15V7M9 14H15M12 11V17','M4 5H20V21H4ZM8 3V7M16 3V7M4 10H20M8 15H12','M16 7A4 4 0 1 1 8 7A4 4 0 1 1 16 7M4 21Q4 14 12 14T20 21'];
const icon=i=>'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round" stroke-linecap="round"><path d="'+paths[i]+'"/></svg>';
const filledPaths=[
 'M2 10 12 1.8 22 10V22H15V14H9V22H2Z',
 'M8 2H16V6H20Q22 6 22 8V20Q22 22 20 22H4Q2 22 2 20V8Q2 6 4 6H8ZM10 4V6H14V4ZM11 10V13H8V15H11V18H13V15H16V13H13V10Z',
 'M7 2H9V5H15V2H17V5H19Q21 5 21 7V20Q21 22 19 22H5Q3 22 3 20V7Q3 5 5 5H7ZM6 9V11H18V9ZM7 14V16H14V14Z',
 'M12 2A5 5 0 1 1 12 12A5 5 0 1 1 12 2M2 22Q2 14 12 14T22 22Z'
]
const solidIcon=i=>`<svg aria-hidden="true" viewBox="0 0 24 24" fill="currentColor"><path fill-rule="evenodd" d="${filledPaths[i]}"/></svg>`

